module DaveTools
  module PinPlan
    # Click pin -> pin to connect. Lines are stored by part id + pin id, so they
    # follow the parts wherever they are moved.
    class ConnectTool
      include ToolHelpers

      def initialize
        @start = nil       # PinInfo of the chain start
        @start_ref = nil
        @hover = nil       # PinInfo
        @hover_edge = nil  # [net, edge]
        @map = {}
      end

      def activate
        status
        Sketchup.active_model.active_view.invalidate
      end

      def deactivate(view)
        PinPlan.hover_net_id = nil
        view.invalidate
      end

      def resume(view)
        status
        view.invalidate
      end

      def status
        Sketchup.status_text =
          if @start_ref
            'PinPlan: click the pin to connect to (keeps chaining). Esc / empty click = stop.'
          else
            'PinPlan: click a pin to start a connection. Hover a line + Delete = remove it. Right-click for net options.'
          end
      end

      def nets
        Store.nets(Sketchup.active_model)
      end

      def pin_text(pi)
        return '' unless pi
        "#{pi.entry.label}.#{pi.pin[:name]}"
      end

      def onMouseMove(_flags, x, y, view)
        @x = x
        @y = y
        @map = Renderer.pin_map(view)
        @hover = Renderer.nearest_pin(@map, x, y, 12)
        @hover_edge = @hover ? nil : Renderer.nearest_edge(@map, nets, x, y, 6)
        model = view.model
        net = nil
        if @hover
          net = NetLogic.net_of(nets, @hover.ref)
          tip = "#{pin_text(@hover)}  [#{@hover.pin[:type]}]"
          tip += "  net: #{net[:name]}" if net
          if @start_ref && @start_ref != @hover.ref
            st = @map[@start_ref]
            tip = "#{pin_text(st)}  ->  #{tip}" if st
          end
          view.tooltip = tip
        elsif @hover_edge
          net = @hover_edge[0]
          e = @hover_edge[1]
          a = @map[[e[0], e[1]]]
          b = @map[[e[2], e[3]]]
          view.tooltip = "#{net[:name]}: #{pin_text(a)} - #{pin_text(b)}   (Delete = remove)"
        else
          view.tooltip = ''
        end
        PinPlan.hover_net_id = net ? net[:id] : nil
        model.active_view.invalidate
      end

      def onLButtonDown(_flags, _x, _y, view)
        unless @hover
          @start_ref = nil
          status
          view.invalidate
          return
        end
        ref = @hover.ref
        if @start_ref.nil?
          @start_ref = ref
        elsif @start_ref == ref
          @start_ref = nil
        else
          a = @map[@start_ref]
          if a.nil?
            @start_ref = ref
          else
            new_nets, msg = NetLogic.connect(nets, @start_ref, ref, a.pin[:name], @hover.pin[:name])
            PinPlan.operation('Connect pins') { |m| Store.set_nets(m, new_nets) }
            Sketchup.status_text = msg
            @start_ref = ref
          end
        end
        view.invalidate
      end

      def onKeyDown(key, _repeat, _flags, view)
        if key == VK_DELETE && @hover_edge
          delete_edge(@hover_edge)
          @hover_edge = nil
          view.invalidate
          return true
        end
        false
      end

      def onCancel(_reason, view)
        if @start_ref
          @start_ref = nil
          status
          view.invalidate
        else
          view.model.select_tool(nil)
        end
      end

      def delete_edge(he)
        net, edge = he
        new_nets = NetLogic.remove_edge(nets, net[:id], edge)
        PinPlan.operation('Delete connection') { |m| Store.set_nets(m, new_nets) }
      end

      def getMenu(menu, _flags, _x, _y, _view)
        hover = @hover
        he = @hover_edge
        net = nil
        if hover
          net = NetLogic.net_of(nets, hover.ref)
          if net
            ref = hover.ref
            menu.add_item("Disconnect #{pin_text(hover)}") do
              new_nets = NetLogic.remove_ref(nets, ref)
              PinPlan.operation('Disconnect pin') { |m| Store.set_nets(m, new_nets) }
            end
          end
        elsif he
          net = he[0]
          menu.add_item('Delete this connection') { delete_edge(he) }
        end
        if net
          id = net[:id]
          menu.add_item("Rename net #{net[:name]}...") { PinPlan.rename_net(id) }
          menu.add_item('Net color...') { PinPlan.recolor_net(id) }
          menu.add_item("Delete whole net #{net[:name]}") { PinPlan.delete_net(id) }
          menu.add_separator
        end
        menu.add_item('Export netlist (CSV)...') { PinPlan.export_netlist }
        menu.add_item('PinPlan Manager...') { Manager.show }
        true
      end

      def draw(view)
        Renderer.draw(view) unless PinPlan.overlay_enabled?(view.model)
        if @hover
          draw_ring(view, @hover.sp, 10, Sketchup::Color.new(255, 200, 0), 3)
        end
        return unless @start_ref
        st = @map[@start_ref]
        return unless st
        draw_ring(view, st.sp, 8, Sketchup::Color.new(255, 80, 0), 3)
        to = @hover ? @hover.sp : Geom::Point3d.new(@x || st.sp.x, @y || st.sp.y, 0)
        view.line_stipple = '_'
        view.line_width = 2
        view.drawing_color = Sketchup::Color.new(255, 80, 0)
        view.draw2d(GL_LINES, [Renderer.flat(st.sp), Renderer.flat(to)])
        view.line_stipple = ''
        view.line_width = 1
      end
    end

    # ---------- net edits shared by tool + manager ----------

    def self.update_net(id, label)
      nets = NetLogic.deep_copy(Store.nets(Sketchup.active_model))
      net = nets.find { |n| n[:id] == id }
      return unless net
      yield net
      operation(label) { |m| Store.set_nets(m, nets) }
    end

    def self.rename_net(id, name = nil)
      net = Store.nets(Sketchup.active_model).find { |n| n[:id] == id }
      return unless net
      if name.nil?
        res = UI.inputbox(['Net name'], [net[:name]], 'Rename net')
        return unless res
        name = res[0]
      end
      name = name.to_s.strip
      return if name.empty?
      update_net(id, 'Rename net') { |n| n[:name] = name }
    end

    def self.recolor_net(id, color = nil)
      net = Store.nets(Sketchup.active_model).find { |n| n[:id] == id }
      return unless net
      if color.nil?
        names = { 'red' => '#e53935', 'black' => '#263238', 'blue' => '#1e88e5', 'green' => '#43a047',
                  'orange' => '#fb8c00', 'purple' => '#8e24aa', 'cyan' => '#00acc1', 'pink' => '#d81b60',
                  'yellow' => '#fdd835', 'white' => '#fafafa', 'brown' => '#6d4c41', 'gray' => '#9e9e9e' }
        res = UI.inputbox(["Color: #rrggbb or #{names.keys.join(', ')}"], [net[:color]], 'Net color')
        return unless res
        color = names[res[0].to_s.strip.downcase] || res[0]
      end
      color = color.to_s.strip
      return unless color =~ /\A#[0-9a-fA-F]{6}\z/
      update_net(id, 'Net color') { |n| n[:color] = color.downcase }
    end

    def self.delete_net(id)
      nets = Store.nets(Sketchup.active_model).reject { |n| n[:id] == id }
      operation('Delete net') { |m| Store.set_nets(m, nets) }
    end
  end
end
