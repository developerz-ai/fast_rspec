# frozen_string_literal: true

module FactoryBot
  # Factory name ↔ class name. Uses the app's inflections when ActiveSupport is loaded and
  # plain English rules otherwise.
  module Naming
    CONSTANT_PATH = /\A(?:::)?[A-Z]\w*(?:::[A-Z]\w*)*\z/

    module_function

    # "Admin::User", "admin/user" and :admin_user style names all resolve; a name that is
    # already a constant path is tried verbatim first ("Admin_Settings_1").
    def constantize(name)
      name = name.to_s
      constant_at(name) || Object.const_get(camelize(name))
    end

    def underscore(name)
      return inflector.underscore(name) if inflector

      name.gsub('::', '/').gsub(/([A-Z]+)(?=[A-Z][a-z])|([a-z\d])(?=[A-Z])/) { "#{::Regexp.last_match(0)}_" }
          .tr('-', '_').downcase
    end

    def camelize(name)
      return inflector.camelize(name) if inflector

      name.split('/').map { |part| part.gsub(/(?:\A|_)([a-z\d]*)/i) { capitalize_first(::Regexp.last_match(1)) } }
          .join('::')
    end

    def pluralize(word)
      return inflector.pluralize(word) if inflector

      case word
      when /(?:s|x|z|ch|sh)\z/ then "#{word}es"
      when /[^aeiou]y\z/ then "#{word.chop}ies"
      else "#{word}s"
      end
    end

    def humanize(name) = name.to_s.sub(/\A_+/, '').delete_suffix('_id').tr('_', ' ').downcase

    def capitalize_first(word) = word.sub(/\A[a-z]/, &:upcase)

    def constant_at(path)
      Object.const_get(path) if CONSTANT_PATH.match?(path)
    rescue NameError => e
      # A NameError from inside the file being autoloaded is the app's bug: let it out.
      raise unless e.name && (path == e.name.to_s || path.split('::').include?(e.name.to_s))
    end

    def inflector
      return unless defined?(::ActiveSupport)

      require 'active_support/inflector'
      ::ActiveSupport::Inflector
    end
  end
end
