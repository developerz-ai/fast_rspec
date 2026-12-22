# frozen_string_literal: true

module RSpec
  module Mocks
    # Lets partial doubles be marshalled, by dumping a copy: `dup` leaves the singleton methods
    # that hold the stubs behind.
    class MarshalExtension
      class << self
        def patch!
          return if Marshal.respond_to?(:dump_with_rspec_mocks)

          Marshal.singleton_class.class_exec do
            def dump_with_rspec_mocks(object, *)
              object = object.dup if !(NilClass === object) && ::RSpec::Mocks.space.registered?(object)
              dump_without_rspec_mocks(object, *)
            end

            alias_method :dump_without_rspec_mocks, :dump
            undef_method :dump
            alias_method :dump, :dump_with_rspec_mocks
          end
        end

        def unpatch!
          return unless Marshal.respond_to?(:dump_with_rspec_mocks)

          Marshal.singleton_class.class_exec do
            undef_method :dump_with_rspec_mocks
            undef_method :dump
            alias_method :dump, :dump_without_rspec_mocks
            undef_method :dump_without_rspec_mocks
          end
        end
      end
    end
  end
end
