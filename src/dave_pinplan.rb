# PinPlan - pinout labels and live connection lines for SketchUp parts.
# Loader file. The extension itself lives in the dave_pinplan folder.

require 'sketchup.rb'
require 'extensions.rb'

module DaveTools
  module PinPlan
    PLUGIN_ID   = 'dave_pinplan'.freeze
    PLUGIN_DIR  = File.join(File.dirname(__FILE__), PLUGIN_ID).freeze
    LOADER_FILE = File.expand_path(__FILE__).freeze
    VERSION     = '1.0.0'.freeze

    unless file_loaded?(__FILE__)
      ex = SketchupExtension.new('PinPlan', File.join(PLUGIN_DIR, 'main'))
      ex.description = 'Define pinouts on your part components and connect pins ' \
                       'with lines that follow the parts when you move them.'
      ex.version     = VERSION
      ex.creator     = 'Dave'
      ex.copyright   = '2026'
      Sketchup.register_extension(ex, true)
      file_loaded(__FILE__)
    end
  end
end
