# frozen_string_literal: true

module RSpec
  module Core
    class Configuration
      # Declares options whose forced (command line) value wins over the assigned one.
      module Settings
        def add_setting(name, opts = {})
          add_read_only_setting(name, opts)
          attr_writer name

          Array(opts[:alias_with]).each do |alias_name|
            alias_method alias_name, name
            alias_method :"#{alias_name}=", :"#{name}="
            define_predicate(alias_name)
          end
        end

        def add_read_only_setting(name, opts = {})
          raise 'Use the instance add_setting method if you want to set a default' if opts.key?(:default)

          define_reader(name)
          define_predicate(name)
        end

        def define_reader(name)
          variable = :"@#{name}"
          remove_method(name) if method_defined?(name, false)
          define_method(name) do
            @preferred_options.key?(name) ? @preferred_options[name] : instance_variable_get(variable)
          end
        end

        def define_predicate(name)
          define_method(:"#{name}?") { __send__(name) ? true : false }
        end
      end
    end
  end
end
