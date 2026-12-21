# frozen_string_literal: true

module FactoryBot
  # Stands in for the instance while attributes_for evaluates blocks: everything the real
  # instance would respond to answers nil.
  class NullObject < ::BasicObject
    # `build_class` is asked at call time: ActiveRecord defines attribute methods lazily.
    def initialize(method_names, build_class = nil)
      @method_names = method_names.map(&:to_s)
      @build_class = build_class
    end

    def respond_to?(name, _include_all = false) # rubocop:disable Style/OptionalBooleanParameter -- Object's signature
      @method_names.include?(name.to_s) || (@build_class ? @build_class.method_defined?(name) : false)
    end

    def method_missing(name, *) # rubocop:disable Style/MissingRespondToMissing -- respond_to? itself is defined above
      super unless respond_to?(name)
    end
  end
end
