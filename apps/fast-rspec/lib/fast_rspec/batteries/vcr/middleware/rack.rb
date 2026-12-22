# frozen_string_literal: true

module VCR
  module Middleware
    # What the block given to VCR::Middleware::Rack fills in.
    class CassetteArguments
      def initialize
        @name = nil
        @options = {}
      end

      def name(name = nil)
        @name = name if name
        @name
      end

      def options(options = {}) = @options.merge!(options)
    end

    # Plays the outside services of a Rack app from a cassette, one request at a time.
    class Rack
      include VariableArgsBlockCaller

      def initialize(app, &block)
        raise ArgumentError, 'You must provide a block to set the cassette options' unless block

        @app = app
        @cassette_arguments_block = block
        @mutex = Mutex.new
      end

      def call(env)
        @mutex.synchronize do
          arguments = CassetteArguments.new
          call_block(@cassette_arguments_block, arguments, env)
          VCR.use_cassette(arguments.name, arguments.options) { @app.call(env) }
        end
      end
    end
  end
end
