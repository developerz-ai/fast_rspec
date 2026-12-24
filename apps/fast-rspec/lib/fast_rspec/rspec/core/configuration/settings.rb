# frozen_string_literal: true

module RSpec
  module Core
    class Configuration
      # Declares options whose forced (command line) value wins over the assigned one.
      module Settings
        def add_setting(name, opts = {})
          attr_writer name # raises if that is no name for a setting

          add_read_only_setting(name, opts)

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

        # As source, not as blocks: several are asked for each example, and those take twice as long.
        def define_reader(name)
          remove_method(name) if method_defined?(name, false)
          class_eval <<~RUBY, __FILE__, __LINE__ + 1
            def #{name} = @preferred_options.key?(:#{name}) ? @preferred_options[:#{name}] : @#{name} # def color = ...
          RUBY
        end

        def define_predicate(name)
          class_eval "def #{name}? = self.#{name} ? true : false", __FILE__, __LINE__ # def color_mode? = ...
        end
      end
    end
  end
end
