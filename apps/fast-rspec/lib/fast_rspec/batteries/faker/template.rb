# frozen_string_literal: true

module FastRspec
  module Batteries
    module Faker
      # Templates of the locale data, "(#{Name.first_name}) #{suffix}", scanned once each.
      module Template
        # A method name (`first_name`), the generator it belongs to unless that is the caller,
        # an opening parenthesis before it and the text after it.
        Token = Struct.new(:opening, :owner, :name, :rest)
        PATTERN = /(\(?)#\{(?:([A-Za-z]+)\.)?([^}]+)\}([^#]++)?/
        LOCK = Mutex.new
        private_constant :PATTERN, :LOCK

        # Replaced, never changed, so that reads need no lock on any engine.
        @tokens = {}.freeze

        # Empty for text that names no generator, which is not worth remembering.
        def self.tokens(template)
          return [].freeze unless template.include?('#{')

          @tokens[template] || LOCK.synchronize do
            tokens = template.scan(PATTERN).map { |parts| Token.new(*parts).freeze }.freeze
            @tokens = @tokens.merge(template => tokens).freeze
            tokens
          end
        end
      end
    end
  end
end
