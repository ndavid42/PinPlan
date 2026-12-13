require 'sketchup.rb'
require 'fileutils'

module DaveTools
  module PinPlan
    dir = File.dirname(__FILE__)
    %w[netlogic store settings index renderer pin_tool connect_tool manager].each do |f|
      require File.join(dir, f)
    end

    @indexes = {}
    @hover_net_id = nil

    class << self
      attr_accessor :hover_net_id

      def index_for(model)
        @indexes[model.guid] ||= Index.new(model)
      end

      def part_label(inst)
        return '?' unless inst && inst.valid?
        n = inst.name.to_s
        n.empty? ? inst.definition.name : n
      end

      def overlay_supported?
        defined?(Sketchup::Overlay) ? true : false
      end

      # Make sure the overlay exists (and is on) for this model.
      def attach(model)
        return unless model
        index_for(model).dirty!
        unless @observed && @observed[model.guid]
          model.add_observer(ModelWatcher.new)
          model.selection.add_observer(SelectionWatcher.new)
          (@observed ||= {})[model.guid] = true
        end
        return unless overlay_supported?
        ov = find_overlay(model)
        unless ov
          ov = PinOverlay.new
          model.overlays.add(ov)
          ov.enabled = true
        end
        ov
      rescue StandardError => e
        puts "PinPlan attach error: #{e.message}"
        nil
      end

      def overlay_enabled?(model)
        return false unless overlay_supported?
        ov = find_overlay(model)
        ov ? ov.enabled? : false
      end

      def find_overlay(model)
        found = nil
        model.overlays.each { |o| found = o if o.overlay_id == 'dave.pinplan.overlay' }
        found
      end

      def ensure_overlay_on(model)
        ov = attach(model)
        ov.enabled = true if ov && !ov.enabled?
      end

      # ---------------- commands ----------------

      def pin_tool
        ensure_overlay_on(Sketchup.active_model)
        Sketchup.active_model.select_tool(PinTool.new)
      end

      def connect_tool
        ensure_overlay_on(Sketchup.active_model)
        Sketchup.active_model.select_tool(ConnectTool.new)
      end

      def cycle_labels
        order = %w[all selected none]
        cur = order.index(Settings['labels']) || 0
        Settings['labels'] = order[(cur + 1) % order.size]
        Sketchup.status_text = "PinPlan labels: #{Settings['labels']}"
        Manager.refresh_soon
      end

      def toggle_lines
        Settings['show_lines'] = !Settings['show_lines']
        Manager.refresh_soon
      end

      def netlist_rows(model)
        idx = index_for(model)
        rows = []
        Store.nets(model).each do |n|
          NetLogic.refs_of(n).each do |pid, pin_id|
            en = idx.by_pid[pid]
            if en && en.inst.valid?
              pin = Store.pin(en.inst.definition, pin_id)
              rows << [n[:name], part_label(en.inst), en.inst.definition.name,
                       pin ? pin[:name] : "#?#{pin_id}", pin ? pin[:type] : '']
            else
              rows << [n[:name], '(missing part)', '', "##{pin_id}", '']
            end
          end
        end
        rows
      end

      def csv_cell(s)
        s = s.to_s
        s =~ /[",;\n]/ ? "\"#{s.gsub('"', '""')}\"" : s
      end

      def export_netlist
        model = Sketchup.active_model
        rows = netlist_rows(model)
        if rows.empty?
          UI.messagebox('There are no connections yet.')
          return
        end
        base = File.basename(model.path.to_s, '.skp')
        base = 'netlist' if base.empty?
        path = UI.savepanel('Export netlist (CSV)', '', "#{base}_netlist.csv")
        return unless path
        path += '.csv' unless path.downcase.end_with?('.csv')
        File.open(path, 'w:UTF-8') do |f|
          f.puts 'Net,Part,Component,Pin,Pin type'
          rows.each { |r| f.puts r.map { |c| csv_cell(c) }.join(',') }
          f.puts
          f.puts 'From part,From pin,To part,To pin,Net'
          idx = index_for(model)
          Store.nets(model).each do |n|
            n[:edges].each do |e|
              a = ref_text(idx, e[0], e[1])
              b = ref_text(idx, e[2], e[3])
              f.puts [a[0], a[1], b[0], b[1], n[:name]].map { |c| csv_cell(c) }.join(',')
            end
          end
        end
        UI.messagebox("Netlist saved:\n#{path}")
      end

      def ref_text(idx, pid, pin_id)
        en = idx.by_pid[pid]
        return ['(missing part)', "##{pin_id}"] unless en && en.inst.valid?
        pin = Store.pin(en.inst.definition, pin_id)
        [part_label(en.inst), pin ? pin[:name] : "##{pin_id}"]
      end

      # Remove connections whose part was deleted (or copied out of reach).
      def cleanup_broken
        model = Sketchup.active_model
        idx = index_for(model)
        idx.dirty!
        nets = Store.nets(model)
        pids = []
        nets.each do |n|
          n[:edges].each do |e|
            [[e[0], e[1]], [e[2], e[3]]].each do |pid, pin_id|
              en = idx.by_pid[pid]
              pids << pid unless en && en.inst.valid? && Store.pin(en.inst.definition, pin_id)
            end
          end
        end
        pids.uniq!
        if pids.empty?
          UI.messagebox('No broken connections found.')
          return
        end
        # pins that were deleted from a part: remove by ref
        new_nets = nets
        nets.each do |n|
          n[:edges].each do |e|
            [[e[0], e[1]], [e[2], e[3]]].each do |ref|
              en = idx.by_pid[ref[0]]
              if en && en.inst.valid? && !Store.pin(en.inst.definition, ref[1])
                new_nets = NetLogic.remove_ref(new_nets, ref)
              end
            end
          end
        end
        missing = pids.reject { |pid| (en = idx.by_pid[pid]) && en.inst.valid? }
        new_nets = NetLogic.remove_pids(new_nets, missing)
        operation('Clean broken connections') { |m| Store.set_nets(m, new_nets) }
      end

      def wipe_model
        msg = "Remove ALL PinPlan pins and connections from this model?\n" \
              '(Can be undone with Edit > Undo.)'
        return unless UI.messagebox(msg, MB_YESNO) == IDYES
        operation('Remove all PinPlan data') { |m| Store.wipe(m) }
      end

      def uninstall
        msg = "Uninstall PinPlan?\n\nThis deletes the extension files:\n" \
              "#{LOADER_FILE}\n#{PLUGIN_DIR}\n\n" \
              'Pin and connection data saved in your models is kept (harmless). ' \
              'Restart SketchUp afterwards.'
        return unless UI.messagebox(msg, MB_YESNO) == IDYES
        begin
          Sketchup.active_model.select_tool(nil)
          Manager.close
          FileUtils.rm_rf(PLUGIN_DIR)
          File.delete(LOADER_FILE) if File.exist?(LOADER_FILE)
          UI.messagebox('PinPlan files removed. Please restart SketchUp.')
        rescue StandardError => e
          UI.messagebox("Could not remove everything: #{e.message}\n\n" \
                        "Delete these by hand:\n#{LOADER_FILE}\n#{PLUGIN_DIR}")
        end
      end

      def help
        UI.messagebox(<<~TXT)
          PinPlan quick guide

          PIN TOOL
          - Select a part (or hover one: Up/Down arrows pick the nesting level), click it.
          - Click a pin / hole: name it.  Shift+click: quick add with the next number.
          - R: row mode - click first and last pin of a row, enter the count
            (e.g. one side of a DIP chip, a header strip).
          - Click an existing pin to rename / retype / delete it.
          - Esc: choose another part.

          CONNECT TOOL
          - Click a pin, then another pin: they get connected. Keep clicking to chain.
          - Esc or a click in empty space ends the chain.
          - Hover a line + Delete key (or right-click) to remove it.
          - Right-click a pin/line: rename net, color, disconnect.

          Pins are stored on the component definition, so all copies of the same part
          share the pinout. Name your instances (Entity Info > Instance, e.g. U1, R3)
          for a readable netlist.
        TXT
      end
    end

    # ---------------- observers ----------------

    class ModelWatcher < Sketchup::ModelObserver
      def changed(model)
        PinPlan.index_for(model).dirty!
        Manager.refresh_soon
      end

      def onTransactionCommit(model)
        changed(model)
      end

      def onTransactionUndo(model)
        changed(model)
      end

      def onTransactionRedo(model)
        changed(model)
      end

      def onActivePathChanged(model)
        changed(model)
      end

      def onPlaceComponent(instance)
        changed(instance.model)
      end
    end

    class SelectionWatcher < Sketchup::SelectionObserver
      def onSelectionBulkChange(_sel)
        Manager.refresh_soon
      end

      def onSelectionCleared(_sel)
        Manager.refresh_soon
      end

      def onSelectionAdded(_sel, _e)
        Manager.refresh_soon
      end

      def onSelectionRemoved(_sel, _e)
        Manager.refresh_soon
      end
    end

    class AppWatcher < Sketchup::AppObserver
      def onNewModel(model)
        PinPlan.attach(model)
      end

      def onOpenModel(model)
        PinPlan.attach(model)
      end
    end

    # ---------------- UI ----------------

    unless file_loaded?(__FILE__)
      Sketchup.add_observer(AppWatcher.new)
      PinPlan.attach(Sketchup.active_model)

      icons = File.join(dir, 'icons')
      cmd = lambda do |name, tip, icon, &blk|
        c = UI::Command.new(name) { blk.call }
        c.tooltip = name
        c.status_bar_text = tip
        if icon
          c.small_icon = File.join(icons, "#{icon}.svg")
          c.large_icon = File.join(icons, "#{icon}.svg")
        end
        c
      end

      c_pins = cmd.call('Pin Tool', 'Define the pinout of a part', 'pins') { PinPlan.pin_tool }
      c_conn = cmd.call('Connect Tool', 'Connect pins with lines', 'connect') { PinPlan.connect_tool }
      c_mgr  = cmd.call('PinPlan Manager', 'Pins, nets and display settings', 'manager') { Manager.show }
      c_lbl  = cmd.call('Cycle Labels (all / selected / none)', 'Pin label visibility', 'labels') { PinPlan.cycle_labels }
      c_lines = cmd.call('Show / Hide Connection Lines', 'Toggle connection lines', 'lines') { PinPlan.toggle_lines }
      c_lines.set_validation_proc { Settings['show_lines'] ? MF_CHECKED : MF_UNCHECKED }

      menu = UI.menu('Extensions').add_submenu('PinPlan')
      menu.add_item(c_pins)
      menu.add_item(c_conn)
      menu.add_item(c_mgr)
      menu.add_separator
      menu.add_item(c_lbl)
      menu.add_item(c_lines)
      menu.add_separator
      menu.add_item('Export Netlist (CSV)...') { PinPlan.export_netlist }
      menu.add_item('Clean Broken Connections') { PinPlan.cleanup_broken }
      menu.add_item('Remove All PinPlan Data From Model...') { PinPlan.wipe_model }
      menu.add_separator
      menu.add_item('Quick Guide') { PinPlan.help }
      menu.add_item('Uninstall PinPlan...') { PinPlan.uninstall }

      tb = UI::Toolbar.new('PinPlan')
      tb.add_item(c_pins)
      tb.add_item(c_conn)
      tb.add_item(c_mgr)
      tb.add_item(c_lbl)
      tb.add_item(c_lines)
      tb.restore

      UI.add_context_menu_handler do |cm|
        sel = Sketchup.active_model.selection
        if sel.size == 1 && (sel[0].is_a?(Sketchup::ComponentInstance) || sel[0].is_a?(Sketchup::Group))
          sub = cm.add_submenu('PinPlan')
          sub.add_item('Edit Pins') { PinPlan.pin_tool }
          sub.add_item('Pin List / Names...') { Manager.show }
        end
      end

      file_loaded(__FILE__)
    end
  end
end
