require 'json'

module DaveTools
  module PinPlan
    DICT = 'DaveTools_PinPlan'.freeze

    PIN_TYPES = %w[signal power ground analog bus nc other].freeze
    TYPE_COLORS = {
      'signal' => '#1e88e5',
      'power'  => '#e53935',
      'ground' => '#263238',
      'analog' => '#8e24aa',
      'bus'    => '#fb8c00',
      'nc'     => '#9e9e9e',
      'other'  => '#43a047'
    }.freeze

    # Reads and writes pin definitions (stored on component definitions, so every
    # copy of the same part shares the pinout) and nets (stored on the model).
    module Store
      @pin_cache = {}
      @net_cache = {}

      class << self
        # ---------- pins ----------
        # pin = { id:, name:, type:, p: [x, y, z] }  (p in the definition's own
        # coordinates, internal units = inches)

        def pins(defn)
          return [] unless defn && defn.valid?
          raw = defn.get_attribute(DICT, 'pins')
          return [] if raw.nil? || raw.empty?
          key = defn.entityID
          cached = @pin_cache[key]
          return cached[1] if cached && cached[0] == raw
          parsed = begin
            JSON.parse(raw, symbolize_names: true)
          rescue JSON::ParserError
            []
          end
          @pin_cache[key] = [raw, parsed]
          parsed
        end

        def has_pins?(defn)
          raw = defn.get_attribute(DICT, 'pins')
          !(raw.nil? || raw.empty? || raw == '[]')
        end

        # Must be called inside an operation.
        def set_pins(defn, list)
          if list.empty?
            defn.delete_attribute(DICT, 'pins')
          else
            defn.set_attribute(DICT, 'pins', JSON.generate(list))
          end
          @pin_cache.delete(defn.entityID)
        end

        def next_pin_id(list)
          (list.map { |p| p[:id] }.max || 0) + 1
        end

        # Next free number name ("1", "2", ...).
        def next_pin_number(list)
          nums = list.map { |p| p[:name].to_s[/\A\d+\z/] }.compact.map(&:to_i)
          (nums.max || 0) + 1
        end

        def pin(defn, pin_id)
          pins(defn).find { |p| p[:id] == pin_id }
        end

        # ---------- nets ----------

        def nets(model)
          raw = model.get_attribute(DICT, 'nets')
          return [] if raw.nil? || raw.empty?
          key = model.guid
          cached = @net_cache[key]
          return cached[1] if cached && cached[0] == raw
          parsed = begin
            JSON.parse(raw, symbolize_names: true)
          rescue JSON::ParserError
            []
          end
          @net_cache[key] = [raw, parsed]
          parsed
        end

        # Must be called inside an operation.
        def set_nets(model, list)
          model.set_attribute(DICT, 'nets', JSON.generate(list))
          @net_cache.delete(model.guid)
        end

        def connected_refs(model)
          set = {}
          nets(model).each do |n|
            n[:edges].each do |e|
              set[[e[0], e[1]]] = n
              set[[e[2], e[3]]] = n
            end
          end
          set
        end

        # Remove every PinPlan attribute from the model.
        def wipe(model)
          model.attribute_dictionaries&.delete(DICT)
          model.definitions.each do |d|
            d.attribute_dictionaries&.delete(DICT)
          end
          @pin_cache.clear
          @net_cache.clear
        end

        def clear_cache
          @pin_cache.clear
          @net_cache.clear
        end
      end
    end

    # Wrap model changes so they are one undo step.
    def self.operation(name)
      model = Sketchup.active_model
      model.start_operation("PinPlan: #{name}", true)
      begin
        yield model
        model.commit_operation
      rescue StandardError => e
        model.abort_operation
        UI.messagebox("PinPlan error: #{e.message}")
        puts e.full_message
      end
      PinPlan.index_for(model).dirty!
      model.active_view.invalidate
      Manager.refresh_soon
    end
  end
end
