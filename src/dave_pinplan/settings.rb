module DaveTools
  module PinPlan
    module Settings
      SECTION = 'DaveTools_PinPlan'.freeze
      DEFAULTS = {
        'show_pins'   => true,
        'labels'      => 'all',      # all | selected | none
        'show_lines'  => true,
        'label_size'  => 9,
        'pin_size'    => 4,
        'line_width'  => 2,
        'show_part'   => false,      # prefix labels with part name
        'pitch_mm'    => 25.4        # hole pitch in model mm (parts modelled 10x)
      }.freeze

      @values = {}

      class << self
        def [](key)
          key = key.to_s
          return @values[key] if @values.key?(key)
          @values[key] = Sketchup.read_default(SECTION, key, DEFAULTS[key])
        end

        def []=(key, value)
          key = key.to_s
          value = cast(key, value)
          @values[key] = value
          Sketchup.write_default(SECTION, key, value)
          Sketchup.active_model&.active_view&.invalidate
        end

        def all
          DEFAULTS.keys.map { |k| [k, self[k]] }.to_h
        end

        def cast(key, value)
          case DEFAULTS[key]
          when true, false then value == true || value.to_s == 'true'
          when Integer then value.to_i
          when Float then value.to_f
          else value.to_s
          end
        end
      end
    end
  end
end
