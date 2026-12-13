# Pure-Ruby net bookkeeping (no SketchUp calls, so it can be tested anywhere).
#
# A net:  { id: Integer, name: String, color: '#rrggbb', edges: [[pidA, pinA, pidB, pinB], ...] }
# A ref (one pin of one placed part): [instance_persistent_id, pin_id]

module DaveTools
  module PinPlan
    module NetLogic
      PALETTE = %w[#1e88e5 #43a047 #fb8c00 #8e24aa #00acc1 #d81b60
                   #7cb342 #f4511e #3949ab #c0ca33 #6d4c41 #00897b].freeze
      POWER_RE  = /\A(\+?\d+(\.\d+)?V\d*|\d+V\d+|VCC|VDD|VIN|VBAT|VBUS|V\+|\+)\z/i
      GROUND_RE = /\A(GND|VSS|0V|AGND|DGND|V-|-)\z/i

      module_function

      def edge_refs(e)
        [[e[0], e[1]], [e[2], e[3]]]
      end

      def refs_of(net)
        net[:edges].flat_map { |e| edge_refs(e) }.uniq
      end

      def net_of(nets, ref)
        nets.find { |n| n[:edges].any? { |e| edge_refs(e).include?(ref) } }
      end

      def next_id(nets)
        (nets.map { |n| n[:id] }.max || 0) + 1
      end

      def same_edge?(e, a, b)
        r = edge_refs(e)
        (r[0] == a && r[1] == b) || (r[0] == b && r[1] == a)
      end

      # Suggest a net name + color from the two pin names (GND / VCC detection).
      def suggest(nets, name_a, name_b)
        [name_a, name_b].each do |nm|
          s = nm.to_s.strip
          return [s.upcase, '#263238'] if s =~ GROUND_RE
          return [s.upcase, '#e53935'] if s =~ POWER_RE
        end
        id = next_id(nets)
        ["N#{id}", PALETTE[(id - 1) % PALETTE.size]]
      end

      # Connect ref a to ref b. Returns [nets, message].
      def connect(nets, a, b, name_a = nil, name_b = nil)
        nets = deep_copy(nets)
        return [nets, 'Same pin'] if a == b
        na = net_of(nets, a)
        nb = net_of(nets, b)
        edge = [a[0], a[1], b[0], b[1]]
        if na && nb && na.equal?(nb)
          if na[:edges].any? { |e| same_edge?(e, a, b) }
            return [nets, 'Already connected']
          end
          na[:edges] << edge
          return [nets, "Added to #{na[:name]}"]
        elsif na && nb
          # merge b's net into a's net, keep a power/ground name if b has one
          keep, drop = na, nb
          if drop[:name] =~ GROUND_RE || drop[:name] =~ POWER_RE
            keep, drop = nb, na unless keep[:name] =~ GROUND_RE || keep[:name] =~ POWER_RE
          end
          keep[:edges].concat(drop[:edges])
          keep[:edges] << edge
          nets.delete_if { |n| n.equal?(drop) }
          return [nets, "Merged #{drop[:name]} into #{keep[:name]}"]
        elsif na || nb
          n = na || nb
          n[:edges] << edge
          return [nets, "Added to #{n[:name]}"]
        else
          name, color = suggest(nets, name_a, name_b)
          name = unique_name(nets, name)
          nets << { id: next_id(nets), name: name, color: color, edges: [edge] }
          return [nets, "New net #{name}"]
        end
      end

      def unique_name(nets, name)
        return name unless nets.any? { |n| n[:name] == name }
        # Power and ground nets with the same name are the same net in practice,
        # but they are only merged when the user connects them. Keep names unique.
        i = 2
        i += 1 while nets.any? { |n| n[:name] == "#{name}_#{i}" }
        "#{name}_#{i}"
      end

      # Remove one edge (by net id and edge array); split the net if needed.
      def remove_edge(nets, net_id, edge)
        nets = deep_copy(nets)
        net = nets.find { |n| n[:id] == net_id }
        return nets unless net
        a, b = edge_refs(edge)
        idx = net[:edges].index { |e| same_edge?(e, a, b) }
        return nets unless idx
        net[:edges].delete_at(idx)
        split(nets, net)
      end

      # Remove every edge touching a pin.
      def remove_ref(nets, ref)
        nets = deep_copy(nets)
        nets.dup.each do |net|
          before = net[:edges].size
          net[:edges].reject! { |e| edge_refs(e).include?(ref) }
          split(nets, net) if net[:edges].size != before
        end
        nets
      end

      # Remove all edges touching any of the given instance ids (broken refs).
      def remove_pids(nets, pids)
        nets = deep_copy(nets)
        nets.dup.each do |net|
          before = net[:edges].size
          net[:edges].reject! { |e| pids.include?(e[0]) || pids.include?(e[2]) }
          split(nets, net) if net[:edges].size != before
        end
        nets
      end

      # Split a net (in place inside nets) into its connected components.
      def split(nets, net)
        comps = components(net[:edges])
        pos = nets.index { |n| n.equal?(net) }
        if comps.empty?
          nets.delete_at(pos)
          return nets
        end
        comps.sort_by! { |c| -c.size }
        net[:edges] = comps.shift
        comps.each do |edges|
          id = next_id(nets)
          nets << { id: id, name: unique_name(nets, "#{net[:name]}_split"),
                    color: PALETTE[(id - 1) % PALETTE.size], edges: edges }
        end
        nets
      end

      # Group edges into connected components (union-find on refs).
      def components(edges)
        parent = {}
        find = lambda do |x|
          parent[x] ||= x
          parent[x] = find.call(parent[x]) if parent[x] != x
          parent[x]
        end
        edges.each do |e|
          a, b = edge_refs(e)
          ra = find.call(a)
          rb = find.call(b)
          parent[ra] = rb if ra != rb
        end
        groups = Hash.new { |h, k| h[k] = [] }
        edges.each { |e| groups[find.call(edge_refs(e)[0])] << e }
        groups.values
      end

      def deep_copy(nets)
        nets.map do |n|
          n.merge(edges: n[:edges].map(&:dup))
        end
      end
    end
  end
end
