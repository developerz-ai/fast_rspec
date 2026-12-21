# frozen_string_literal: true

require 'generators/rspec'

module Rspec
  module Generators
    class ChannelGenerator < Base
      def create_channel_spec
        template 'channel_spec.rb.erb',
                 target_path('channels', class_path, "#{with_suffix(file_name, '_channel')}_spec.rb")
      end
    end
  end
end
