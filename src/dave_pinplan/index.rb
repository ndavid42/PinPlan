module DaveTools
  module PinPlan
    # Finds every placed part that has pins (also inside groups / sub-assemblies)
    # and remembers its nesting path. The path is cached; positions are read live
    # every frame, so lines follow parts while they are being moved.
    class Index
      Entry = Struct.new(:inst, :chain) do
        def pid
          inst.persistent_id
        end

        def label
          PinPlan.part_label(inst)
        end
      end

      MAX_DEPTH = 16

      def initialize(model)
        @model = model
        @dirty = true
        @entries = []
        @by_pid = {}
      end

      def dirty!
        @dirty = true
      end

      def entries
        rebuild if @dirty
        @entries
      end

      def by_pid
        rebuild if @dirty
        @by_pid
      end

      def rebuild
        @entries = []
        @by_pid = {}
        @memo = {}
        walk(@model.entities, [])
        @dirty = false
      rescue StandardError => e
        puts "PinPlan index error: #{e.message}"
        @dirty = false
      end

      def valid?(entry)
        entry.chain.all?(&:valid?)
      end

      def visible?(entry)
        entry.chain.all? { |e| e.visible? && e.layer.visible? }
      end

      # World transformation of a nesting chain [outer, ..., part].
      # Handles SketchUp's quirk: while a group/component is open for editing,
      # the instances directly inside it report their transformation in world
      # coordinates already.
      def self.world_transform(model, chain)
        ap = model.active_path || []
        k = 0
        k += 1 while k < ap.size && k < chain.size && ap[k] == chain[k]
        if !ap.empty? && k == ap.size && chain.size > k
          t = chain[k].transformation
          chain[(k + 1)..-1].each { |e| t = t * e.transformation }
          t
        else
          chain.inject(Geom::Transformation.new) { |t, e| t * e.transformation }
        end
      end

      def world_transform(entry)
        Index.world_transform(@model, entry.chain)
      end

      private

      def instance?(e)
        e.is_a?(Sketchup::ComponentInstance) || e.is_a?(Sketchup::Group)
      end

      def walk(ents, chain)
        return if chain.size >= MAX_DEPTH
        ents.each do |e|
          next unless instance?(e)
          d = e.definition
          c = chain + [e]
          if Store.has_pins?(d)
            entry = Entry.new(e, c)
            @entries << entry
            @by_pid[e.persistent_id] ||= entry
          end
          walk(d.entities, c) if contains_pins?(d)
        end
      end

      # Does this definition contain (at any depth) a part with pins?
      def contains_pins?(defn)
        return @memo[defn] if @memo.key?(defn)
        @memo[defn] = false # guard against recursion
        found = false
        defn.entities.each do |e|
          next unless instance?(e)
          d = e.definition
          if Store.has_pins?(d) || contains_pins?(d)
            found = true
            break
          end
        end
        @memo[defn] = found
      end
    end
  end
end
