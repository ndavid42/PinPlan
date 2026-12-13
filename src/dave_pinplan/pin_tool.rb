module DaveTools
  module PinPlan
    module ToolHelpers
      BOX_EDGES = [[0, 1], [1, 3], [3, 2], [2, 0], [4, 5], [5, 7], [7, 6], [6, 4],
                   [0, 4], [1, 5], [2, 6], [3, 7]].freeze

      def instance?(e)
        e.is_a?(Sketchup::ComponentInstance) || e.is_a?(Sketchup::Group)
      end

      def draw_box(view, chain, color, width)
        t = Index.world_transform(view.model, chain)
        bb = chain.last.definition.bounds
        pts = (0..7).map { |i| view.screen_coords(bb.corner(i).transform(t)) }
        seg = BOX_EDGES.flat_map { |a, b| [Renderer.flat(pts[a]), Renderer.flat(pts[b])] }
        view.line_stipple = ''
        view.line_width = width
        view.drawing_color = color
        view.draw2d(GL_LINES, seg)
        view.line_width = 1
      end

      def draw_ring(view, sp, r, color, width = 2)
        pts = (0..16).map do |i|
          a = Math::PI * 2 * i / 16
          Geom::Point3d.new(sp.x + r * Math.cos(a), sp.y + r * Math.sin(a), 0)
        end
        view.line_stipple = ''
        view.line_width = width
        view.drawing_color = color
        view.draw2d(GL_LINE_STRIP, pts)
        view.line_width = 1
      end

      def draw_cross(view, sp, r, color)
        view.line_width = 2
        view.line_stipple = ''
        view.drawing_color = color
        view.draw2d(GL_LINES, [Geom::Point3d.new(sp.x - r, sp.y, 0), Geom::Point3d.new(sp.x + r, sp.y, 0),
                               Geom::Point3d.new(sp.x, sp.y - r, 0), Geom::Point3d.new(sp.x, sp.y + r, 0)])
        view.line_width = 1
      end

      def guess_type(name, fallback)
        s = name.to_s.strip
        return 'ground' if s =~ NetLogic::GROUND_RE
        return 'power' if s =~ NetLogic::POWER_RE
        return 'nc' if s =~ /\A(NC|N\/C)\z/i
        fallback
      end
    end

    # Click points on a part to define its pins.
    class PinTool
      include ToolHelpers

      KEY_R = 82
      KEY_TAB = 9

      def initialize
        @ip = Sketchup::InputPoint.new
        @target = nil
        @cands = []
        @level = 0
        @row_mode = false
        @row_start = nil
        @point = nil
        @hover = nil
      end

      def activate
        m = Sketchup.active_model
        sel = m.selection
        @target = (m.active_path || []) + [sel[0]] if sel.size == 1 && instance?(sel[0])
        status
        m.active_view.invalidate
      end

      def deactivate(view)
        view.invalidate
      end

      def resume(view)
        status
        view.invalidate
      end

      def status
        Sketchup.status_text =
          if @target.nil?
            'PinPlan: click the part to edit pins.  Up/Down arrow = choose nesting level.'
          elsif @row_mode && @row_start
            'PinPlan ROW: click the LAST pin of the row.  Esc = cancel.'
          elsif @row_mode
            'PinPlan ROW: click the FIRST pin of the row.  Esc = cancel.'
          else
            "PinPlan [#{PinPlan.part_label(@target.last)}]: click = add pin, Shift+click = quick add, " \
              'click pin = edit, R/Tab = row of pins, Esc = other part.'
          end
      end

      def target_valid?
        @target && @target.all?(&:valid?)
      end

      def world_t(view)
        Index.world_transform(view.model, @target)
      end

      def target_pin_screen(view)
        t = world_t(view)
        Store.pins(@target.last.definition).map do |p|
          [p, view.screen_coords(Geom::Point3d.new(*p[:p]).transform(t))]
        end
      end

      # Snap to circle centres (pin legs, holes), otherwise the inferred point.
      def snap(ip)
        return nil unless ip.valid?
        t = ip.transformation
        if (e = ip.edge) && (c = e.curve).is_a?(Sketchup::ArcCurve)
          return c.center.transform(t)
        end
        if (f = ip.face) && (cen = circle_center(f))
          return cen.transform(t)
        end
        ip.position
      end

      def circle_center(face)
        edges = face.outer_loop.edges
        curves = edges.map(&:curve).uniq
        return nil unless curves.all? { |c| c.is_a?(Sketchup::ArcCurve) }
        c0 = curves[0].center
        return nil unless curves.all? { |c| c.center.distance(c0) < 0.001 }
        c0
      end

      def onMouseMove(_flags, x, y, view)
        @x = x
        @y = y
        @target = nil if @target && !target_valid?
        if @target
          @ip.pick(view, x, y)
          @point = snap(@ip)
          @hover = nil
          best = 10
          target_pin_screen(view).each do |p, sp|
            d = Math.sqrt((sp.x - x)**2 + (sp.y - y)**2)
            if d <= best
              best = d
              @hover = p
            end
          end
          view.tooltip = @hover ? "Pin #{@hover[:name]} (#{@hover[:type]}) - click to edit" : ''
        else
          ph = view.pick_helper
          ph.do_pick(x, y)
          path = ph.path_at(0) || []
          base = view.model.active_path || []
          path = base + path unless base.empty? || path[0...base.size] == base
          cands = []
          path.each_with_index do |e, i|
            next if i < base.size
            cands << path[0..i] if instance?(e)
          end
          @level = 0 if cands.first != @cands.first
          @cands = cands
          @level = @level.clamp(0, [@cands.size - 1, 0].max)
          cand = @cands[@level]
          view.tooltip = cand ? "#{PinPlan.part_label(cand.last)} (#{cand.last.definition.name})" : ''
        end
        view.invalidate
      end

      def onLButtonDown(flags, _x, _y, view)
        unless @target
          cand = @cands[@level]
          return unless cand
          @target = cand
          @cands = []
          status
          view.invalidate
          return
        end
        if @hover && !@row_mode
          edit_pin(@hover)
          return
        end
        return unless @point
        if @row_mode
          if @row_start.nil?
            @row_start = @point
          else
            row_dialog(view, @row_start, @point)
            @row_start = nil
            @row_mode = false
          end
          status
          view.invalidate
          return
        end
        quick = (flags & CONSTRAIN_MODIFIER_MASK) != 0
        add_pin(view, @point, quick)
      end

      def add_pin(view, world_pt, quick)
        defn = @target.last.definition
        list = Store.pins(defn).map(&:dup)
        name = Store.next_pin_number(list).to_s
        type = 'signal'
        unless quick
          res = UI.inputbox(['Pin name', 'Type'], [name, 'signal'], ['', PIN_TYPES.join('|')], 'New pin')
          return unless res
          name = res[0].to_s.strip
          return if name.empty?
          type = guess_type(name, res[1])
        end
        local = world_pt.transform(world_t(view).inverse)
        list << { id: Store.next_pin_id(list), name: name, type: type, p: local.to_a }
        PinPlan.operation("Add pin #{name}") { Store.set_pins(defn, list) }
        Sketchup.status_text = "Added pin #{name}"
      end

      def edit_pin(pin)
        defn = @target.last.definition
        res = UI.inputbox(['Pin name', 'Type', 'Action'], [pin[:name], pin[:type], 'Save'],
                          ['', PIN_TYPES.join('|'), 'Save|Delete'], 'Edit pin')
        return unless res
        if res[2] == 'Delete'
          PinPlan.delete_pins(defn, [pin[:id]])
          return
        end
        name = res[0].to_s.strip
        return if name.empty?
        list = Store.pins(defn).map(&:dup)
        p = list.find { |x| x[:id] == pin[:id] }
        return unless p
        p[:name] = name
        p[:type] = res[1] == pin[:type] && name != pin[:name] ? guess_type(name, res[1]) : res[1]
        PinPlan.operation("Edit pin #{name}") { Store.set_pins(defn, list) }
      end

      def row_dialog(view, a, b)
        pitch = Settings['pitch_mm'].to_f.mm
        dist = a.distance(b)
        guess = pitch > 0 ? (dist / pitch).round + 1 : 2
        guess = 2 if guess < 2
        defn = @target.last.definition
        list = Store.pins(defn).map(&:dup)
        res = UI.inputbox(['Pins in this row', 'First pin number', 'Number step (+1 / -1)',
                           'Names (optional, comma separated)', 'Type'],
                          [guess, Store.next_pin_number(list), 1, '', 'signal'],
                          ['', '', '', '', PIN_TYPES.join('|')], 'Row of pins')
        return unless res
        n = res[0].to_i
        return if n < 1
        first = res[1].to_i
        step = res[2].to_i
        step = 1 if step.zero?
        names = res[3].to_s.split(',').map(&:strip)
        inv = world_t(view).inverse
        la = a.transform(inv)
        lb = b.transform(inv)
        n.times do |i|
          f = n == 1 ? 0.0 : i.to_f / (n - 1)
          pt = Geom.linear_combination(1.0 - f, la, f, lb)
          name = names[i] && !names[i].empty? ? names[i] : (first + step * i).to_s
          list << { id: Store.next_pin_id(list), name: name, type: guess_type(name, res[4]), p: pt.to_a }
        end
        PinPlan.operation("Add #{n} pins") { Store.set_pins(defn, list) }
      end

      def onKeyDown(key, _repeat, _flags, view)
        if @target.nil? && (key == VK_UP || key == VK_DOWN)
          @level += key == VK_DOWN ? 1 : -1
          @level = @level.clamp(0, [@cands.size - 1, 0].max)
          cand = @cands[@level]
          view.tooltip = cand ? PinPlan.part_label(cand.last) : ''
          view.invalidate
          return true
        end
        if @target && (key == KEY_R || key == KEY_TAB)
          @row_mode = !@row_mode
          @row_start = nil
          status
          view.invalidate
          return true
        end
        false
      end

      def onCancel(_reason, view)
        if @row_start
          @row_start = nil
        elsif @row_mode
          @row_mode = false
        elsif @target
          @target = nil
          view.model.selection.clear
        else
          view.model.select_tool(nil)
          return
        end
        status
        view.invalidate
      end

      def getMenu(menu, _flags, _x, _y, _view)
        if @hover
          pin = @hover
          menu.add_item("Edit pin #{pin[:name]}...") { edit_pin(pin) }
          menu.add_item("Delete pin #{pin[:name]}") { PinPlan.delete_pins(@target.last.definition, [pin[:id]]) }
          menu.add_separator
        end
        if @target
          menu.add_item('Row of pins (R)') do
            @row_mode = true
            @row_start = nil
            status
          end
          menu.add_item('Pin list / paste names...') { Manager.show }
          menu.add_item('Choose another part (Esc)') do
            @target = nil
            status
          end
        end
        true
      end

      def draw(view)
        Renderer.draw(view) unless PinPlan.overlay_enabled?(view.model)
        if @target.nil?
          cand = @cands[@level]
          draw_box(view, cand, Sketchup::Color.new(255, 200, 0), 2) if cand && cand.all?(&:valid?)
          return
        end
        return unless target_valid?
        draw_box(view, @target, Sketchup::Color.new(0, 190, 255), 1)
        if @hover
          t = world_t(view)
          sp = view.screen_coords(Geom::Point3d.new(*@hover[:p]).transform(t))
          draw_ring(view, sp, 10, Sketchup::Color.new(255, 200, 0), 3)
          return
        end
        @ip.draw(view) if @ip.display?
        return unless @point
        sp = view.screen_coords(@point)
        draw_cross(view, sp, 8, Sketchup::Color.new(255, 80, 0))
        return unless @row_mode && @row_start
        a = view.screen_coords(@row_start)
        view.line_stipple = '-'
        view.line_width = 1
        view.drawing_color = Sketchup::Color.new(255, 80, 0)
        view.draw2d(GL_LINES, [Renderer.flat(a), Renderer.flat(sp)])
        view.line_stipple = ''
        pitch = Settings['pitch_mm'].to_f.mm
        n = pitch > 0 ? (@row_start.distance(@point) / pitch).round + 1 : 2
        n = n.clamp(2, 200)
        n.times do |i|
          f = i.to_f / (n - 1)
          p = Geom.linear_combination(1.0 - f, a, f, sp)
          draw_ring(view, p, 4, Sketchup::Color.new(255, 80, 0), 2)
        end
        view.draw_text(Geom::Point3d.new(sp.x + 12, sp.y + 8, 0), "#{n} pins", size: 10, color: 'orange')
      end
    end

    # Delete pins of a definition and every connection that used them.
    def self.delete_pins(defn, pin_ids)
      model = Sketchup.active_model
      list = Store.pins(defn).reject { |p| pin_ids.include?(p[:id]) }
      nets = Store.nets(model)
      pids = defn.instances.map(&:persistent_id)
      pids.each do |pid|
        pin_ids.each { |id| nets = NetLogic.remove_ref(nets, [pid, id]) }
      end
      operation('Delete pin') do |m|
        Store.set_pins(defn, list)
        Store.set_nets(m, nets)
      end
    end
  end
end
