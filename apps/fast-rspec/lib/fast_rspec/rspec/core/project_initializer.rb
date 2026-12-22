# frozen_string_literal: true

require 'fast_rspec/rspec/support/directory_maker'

module RSpec
  module Core
    # Creates `.rspec` and `spec/spec_helper.rb` for `rspec --init`, never replacing a file.
    class ProjectInitializer
      DOT_RSPEC_FILE = '.rspec'
      SPEC_HELPER_FILE = 'spec/spec_helper.rb'
      TEMPLATES = File.expand_path('project_initializer', __dir__)
      # Stored under other names than they are created with: hidden files are easily lost when a
      # gem is packaged, and linters would rewrite a Ruby file.
      DEFAULT_DOT_RSPEC = "--require spec_helper\n"
      DEFAULT_SPEC_HELPER = File.join(TEMPLATES, 'spec_helper.template')

      attr_reader :destination, :stream, :template_path

      def initialize(opts = {})
        @destination = opts.fetch(:destination) { Dir.getwd }
        @stream = opts.fetch(:report_stream) { $stdout }
        @template_path = opts.fetch(:template_path, TEMPLATES)
      end

      def run
        [DOT_RSPEC_FILE, SPEC_HELPER_FILE].each { |file| create(file) }
      end

      private

      def create(file)
        target = File.join(destination, file)
        return stream.puts("   exist   #{file}") if File.exist?(target)

        stream.puts "  create   #{file}"
        RSpec::Support::DirectoryMaker.mkdir_p(File.dirname(target))
        File.write(target, template(file))
      end

      def template(file)
        return File.read(File.join(template_path, file)) unless template_path == TEMPLATES

        file == DOT_RSPEC_FILE ? DEFAULT_DOT_RSPEC : File.read(DEFAULT_SPEC_HELPER)
      end
    end
  end
end
