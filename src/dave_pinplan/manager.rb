require 'json'

module DaveTools
  module PinPlan
    # HTML dialog: pin list of the selected part, nets, display settings.
    module Manager
      @dlg = nil
      @pending = false
      @defn = nil

      class << self
        def show
          if @dlg && @dlg.visible?
            @dlg.bring_to_front
            push
            return
          end
          @dlg = UI::HtmlDialog.new(
            dialog_title: 'PinPlan',
            preferences_key: 'DaveTools_PinPlan_Manager',
            width: 440, height: 680, min_width: 340, min_height: 300,
            scrollable: true, resizable: true,
            style: UI::HtmlDialog::STYLE_DIALOG
          )
          @dlg.set_file(File.join(File.dirname(__FILE__), 'manager.html'))
          register(@dlg)
          @dlg.show
        end

        def close
          @dlg.close if @dlg && @dlg.visible?
        end

        def refresh_soon
          return unless @dlg && @dlg.visible?
          return if @pending
          @pending = true
          UI.start_timer(0.15, false) do
            @pending = false
            push
          end
        end

        def selected_part(model)
          sel = model.selection
          return nil unless sel.size == 1
          e = sel[0]
          e.is_a?(Sketchup::ComponentInstance) || e.is_a?(Sketchup::Group) ? e : nil
        end

        def natural_key(s)
          s.to_s.scan(/\d+|\D+/).map { |t| t =~ /\d/ ? [0, t.to_i, ''] : [1, 0, t.downcase] }
        end

        def state
          model = Sketchup.active_model
          inst = selected_part(model)
          @defn = inst ? inst.definition : nil
          part = nil
          if inst
            pins = Store.pins(@defn).sort_by { |p| natural_key(p[:name]) }
            conn = Store.connected_refs(model)
            pid = inst.persistent_id
            part = {
              label: PinPlan.part_label(inst),
              defname: @defn.name,
              shared: @defn.count_used_instances,
              pins: pins.map do |p|
                n = conn[[pid, p[:id]]]
                { id: p[:id], name: p[:name], type: p[:type], net: n ? n[:name] : '' }
              end
            }
          end
          idx = PinPlan.index_for(model)
          nets = Store.nets(model).sort_by { |n| natural_key(n[:name]) }.map do |n|
            broken = 0
            members = NetLogic.refs_of(n).map do |pid2, pin_id|
              txt = PinPlan.ref_text(idx, pid2, pin_id)
              broken += 1 if txt[0] == '(missing part)'
              "#{txt[0]}.#{txt[1]}"
            end
            { id: n[:id], name: n[:name], color: n[:color], members: members,
              edges: n[:edges].size, broken: broken }
          end
          { part: part, nets: nets, settings: Settings.all, types: PIN_TYPES,
            type_colors: TYPE_COLORS, overlay: PinPlan.overlay_enabled?(model) }
        end

        def push
          return unless @dlg && @dlg.visible?
          @dlg.execute_script("render(#{JSON.generate(state)})")
        rescue StandardError => e
          puts "PinPlan manager error: #{e.message}"
        end

        def with_pins
          return unless @defn && @defn.valid?
          list = Store.pins(@defn).map(&:dup)
          yield list
        end

        def register(d)
          d.add_action_callback('ready') { push }

          d.add_action_callback('rename_pin') do |_c, id, name|
            name = name.to_s.strip
            next if name.empty?
            defn = @defn
            with_pins do |list|
              p = list.find { |x| x[:id] == id.to_i }
              next unless p
              p[:name] = name
              PinPlan.operation('Rename pin') { Store.set_pins(defn, list) }
            end
          end

          d.add_action_callback('pin_type') do |_c, id, type|
            defn = @defn
            with_pins do |list|
              p = list.find { |x| x[:id] == id.to_i }
              next unless p && PIN_TYPES.include?(type)
              p[:type] = type
              PinPlan.operation('Pin type') { Store.set_pins(defn, list) }
            end
          end

          d.add_action_callback('delete_pin') do |_c, id|
            PinPlan.delete_pins(@defn, [id.to_i]) if @defn && @defn.valid?
          end

          d.add_action_callback('delete_all_pins') do |_c|
            next unless @defn && @defn.valid?
            if UI.messagebox("Delete all pins of #{@defn.name}?", MB_YESNO) == IDYES
              PinPlan.delete_pins(@defn, Store.pins(@defn).map { |p| p[:id] })
            end
          end

          d.add_action_callback('apply_names') do |_c, text, order|
            defn = @defn
            names = text.to_s.split(/[\n,;\t]+/).map(&:strip).reject(&:empty?)
            next if names.empty?
            with_pins do |list|
              sorted = order == 'created' ? list.sort_by { |p| p[:id] } : list.sort_by { |p| natural_key(p[:name]) }
              sorted.each_with_index do |p, i|
                break if i >= names.size
                p[:name] = names[i]
                p[:type] = 'ground' if names[i] =~ NetLogic::GROUND_RE
                p[:type] = 'power' if names[i] =~ NetLogic::POWER_RE
              end
              PinPlan.operation('Name pins') { Store.set_pins(defn, list) }
            end
          end

          d.add_action_callback('rename_net') { |_c, id, name| PinPlan.rename_net(id.to_i, name) }
          d.add_action_callback('net_color') { |_c, id, color| PinPlan.recolor_net(id.to_i, color) }
          d.add_action_callback('delete_net') do |_c, id|
            PinPlan.delete_net(id.to_i)
          end
          d.add_action_callback('hover_net') do |_c, id|
            PinPlan.hover_net_id = id.nil? || id.to_s.empty? ? nil : id.to_i
            Sketchup.active_model.active_view.invalidate
          end

          d.add_action_callback('setting') do |_c, key, value|
            Settings[key] = value if Settings::DEFAULTS.key?(key.to_s)
          end

          d.add_action_callback('overlay') do |_c, on|
            PinPlan.ensure_overlay_on(Sketchup.active_model) if on
            push
          end

          d.add_action_callback('tool') do |_c, name|
            case name
            when 'pins' then PinPlan.pin_tool
            when 'connect' then PinPlan.connect_tool
            end
          end

          d.add_action_callback('export') { PinPlan.export_netlist }
          d.add_action_callback('cleanup') { PinPlan.cleanup_broken }
          d.add_action_callback('help') { PinPlan.help }
          d.set_on_closed { PinPlan.hover_net_id = nil }
        end
      end
    end
  end
end
