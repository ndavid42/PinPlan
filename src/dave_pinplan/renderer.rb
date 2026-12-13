module DaveTools
  module PinPlan
    # Draws pins, labels and connection lines. Everything is drawn in screen
    # space every frame from the parts' current positions.
    module Renderer
      PinInfo = Struct.new(:ref, :sp, :wp, :entry, :pin)

      @colors = {}

      class << self
        def color(hex)
          @colors[hex] ||= begin
            h = hex.to_s.delete('#')
            h = '888888' unless h =~ /\A[0-9a-fA-F]{6}\z/
            Sketchup::Color.new(h[0, 2].to_i(16), h[2, 2].to_i(16), h[4, 2].to_i(16))
          end
        end

        def in_front?(view, wp)
          cam = view.camera
          return true unless cam.perspective?
          (wp - cam.eye).dot(cam.direction) > 0.0
        end

        # ref => PinInfo for every visible pin of every visible part.
        def pin_map(view)
          model = view.model
          idx = PinPlan.index_for(model)
          map = {}
          idx.entries.each do |en|
            next unless idx.valid?(en) && idx.visible?(en)
            t = idx.world_transform(en)
            pid = en.inst.persistent_id
            Store.pins(en.inst.definition).each do |pin|
              wp = Geom::Point3d.new(*pin[:p]).transform(t)
              next unless in_front?(view, wp)
              sp = view.screen_coords(wp)
              map[[pid, pin[:id]]] = PinInfo.new([pid, pin[:id]], sp, wp, en, pin)
            end
          end
          map
        end

        def selected_set(model)
          h = {}
          model.selection.each { |e| h[e] = true }
          h
        end

        def draw(view)
          model = view.model
          map = pin_map(view)
          nets = Store.nets(model)
          hover_net = PinPlan.hover_net_id

          draw_lines(view, map, nets, hover_net) if Settings['show_lines']
          return unless Settings['show_pins']

          connected = Store.connected_refs(model)
          hover_refs = {}
          if hover_net
            n = nets.find { |x| x[:id] == hover_net }
            NetLogic.refs_of(n).each { |r| hover_refs[r] = true } if n
          end
          draw_pins(view, map, connected, hover_refs)
          draw_labels(view, map, hover_refs)
        end

        def draw_lines(view, map, nets, hover_net)
          base = Settings['line_width']
          nets.each do |net|
            pts = []
            net[:edges].each do |e|
              a = map[[e[0], e[1]]]
              b = map[[e[2], e[3]]]
              next unless a && b
              pts << flat(a.sp) << flat(b.sp)
            end
            next if pts.empty?
            hot = net[:id] == hover_net
            view.line_stipple = ''
            view.line_width = hot ? base + 3 : base
            view.drawing_color = color(net[:color])
            view.draw2d(GL_LINES, pts)
            next unless hot
            # net name on the first edge
            mid = Geom.linear_combination(0.5, pts[0], 0.5, pts[1])
            text_box(view, mid, net[:name], color(net[:color]))
          end
          view.line_width = 1
        end

        def draw_pins(view, map, connected, hover_refs)
          s = Settings['pin_size']
          view.line_stipple = ''
          map.each_value do |pi|
            c = color(TYPE_COLORS[pi.pin[:type]] || TYPE_COLORS['other'])
            x = pi.sp.x
            y = pi.sp.y
            sz = hover_refs[pi.ref] ? s + 3 : s
            quad = [Geom::Point3d.new(x - sz, y - sz, 0), Geom::Point3d.new(x + sz, y - sz, 0),
                    Geom::Point3d.new(x + sz, y + sz, 0), Geom::Point3d.new(x - sz, y + sz, 0)]
            view.drawing_color = 'white'
            view.line_width = 3
            view.draw2d(GL_LINE_LOOP, quad)
            view.drawing_color = c
            view.line_width = 2
            if connected[pi.ref]
              view.draw2d(GL_QUADS, quad)
            else
              view.draw2d(GL_LINE_LOOP, quad)
            end
          end
          view.line_width = 1
        end

        def draw_labels(view, map, hover_refs)
          mode = Settings['labels']
          return if mode == 'none' && hover_refs.empty?
          sel = mode == 'selected' ? selected_set(view.model) : nil
          show_part = Settings['show_part']
          map.each_value do |pi|
            show = case mode
                   when 'all' then true
                   when 'selected' then pi.entry.chain.any? { |e| sel[e] }
                   else false
                   end
            show ||= hover_refs[pi.ref]
            next unless show
            txt = pi.pin[:name].to_s
            txt = "#{pi.entry.label}.#{txt}" if show_part
            off = Settings['pin_size'] + 4
            pt = Geom::Point3d.new(pi.sp.x + off, pi.sp.y - off, 0)
            text_box(view, pt, txt, color(TYPE_COLORS[pi.pin[:type]] || '#43a047'))
          end
        end

        # Text with a dark background box; pt is the left-middle of the text.
        def text_box(view, pt, txt, accent = nil)
          size = Settings['label_size']
          h = size * 1.6
          w = txt.length * size * 0.72 + 6
          x = pt.x
          y = pt.y - h / 2.0
          box = [Geom::Point3d.new(x, y, 0), Geom::Point3d.new(x + w, y, 0),
                 Geom::Point3d.new(x + w, y + h, 0), Geom::Point3d.new(x, y + h, 0)]
          view.drawing_color = Sketchup::Color.new(20, 20, 20, 190)
          view.draw2d(GL_QUADS, box)
          if accent
            view.drawing_color = accent
            view.line_width = 2
            view.draw2d(GL_LINES, [box[0], box[3]])
            view.line_width = 1
          end
          view.draw_text(Geom::Point3d.new(x + 4, y + (h - size * 1.33) / 2.0, 0), txt,
                         size: size, color: 'white')
        end

        def flat(p)
          Geom::Point3d.new(p.x, p.y, 0)
        end

        # Distance (px) from screen point (x, y) to segment a-b.
        def seg_dist(x, y, a, b)
          dx = b.x - a.x
          dy = b.y - a.y
          len2 = dx * dx + dy * dy
          t = len2.zero? ? 0.0 : (((x - a.x) * dx + (y - a.y) * dy) / len2).clamp(0.0, 1.0)
          px = a.x + t * dx
          py = a.y + t * dy
          Math.sqrt((x - px)**2 + (y - py)**2)
        end

        def nearest_pin(map, x, y, max_px = 12, filter = nil)
          best = nil
          bd = max_px
          map.each_value do |pi|
            next if filter && !filter.call(pi)
            d = Math.sqrt((pi.sp.x - x)**2 + (pi.sp.y - y)**2)
            if d <= bd
              bd = d
              best = pi
            end
          end
          best
        end

        # [net, edge] of the connection line nearest to (x, y).
        def nearest_edge(map, nets, x, y, max_px = 6)
          best = nil
          bd = max_px
          nets.each do |n|
            n[:edges].each do |e|
              a = map[[e[0], e[1]]]
              b = map[[e[2], e[3]]]
              next unless a && b
              d = seg_dist(x, y, a.sp, b.sp)
              if d <= bd
                bd = d
                best = [n, e]
              end
            end
          end
          best
        end
      end
    end

    if defined?(Sketchup::Overlay)
      class PinOverlay < Sketchup::Overlay
        def initialize
          super('dave.pinplan.overlay', 'PinPlan pins & connections',
                description: 'Pin labels and connection lines of PinPlan parts.')
        end

        def draw(view)
          Renderer.draw(view)
        rescue StandardError => e
          puts "PinPlan overlay error: #{e.message}"
        end
      end
    end
  end
end
