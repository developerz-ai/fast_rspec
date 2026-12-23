# frozen_string_literal: true

require 'fast_rspec/rspec/support'
require 'fast_rspec/rspec/support/matcher_definition'

module RSpec
  module Support
    # Renders objects for failure messages: like `inspect`, but precise about times, readable
    # for matchers and delegators, safe on BasicObjects, and bounded in length.
    class ObjectFormatter
      ELLIPSIS = '...'
      TIME_FORMAT = '%Y-%m-%d %H:%M:%S.%N %z'
      DATE_TIME_FORMAT = '%a, %d %b %Y %H:%M:%S.%N %z'
      PARTIAL_ESCAPE_CODE = /\e\[\d+$/

      # Text that inspects and pretty-prints as itself, to sit inside a real Array or Hash.
      InspectableItem = Struct.new(:text) do
        def inspect = text

        def pretty_print(printer) = printer.text(text)
      end

      # An object and its text. Upstream has a class per kind of object, and sorts the keys of a hash
      # by what Struct makes of these: class and object are what decides there.
      Inspected = Struct.new(:object, :text, :kind) do
        def inspect = text

        def pretty_print(printer) = printer.text(text)

        def to_s = "#<struct #{ObjectFormatter}::#{kind}Inspector object=#{object.inspect}, "
      end

      class << self
        def default_instance = @default_instance ||= new

        def format(object) = default_instance.format(object)

        def prepare_for_inspection(object) = default_instance.prepare_for_inspection(object)
      end

      attr_accessor :max_formatted_output_length

      def initialize(max_formatted_output_length = 200)
        @max_formatted_output_length = max_formatted_output_length
      end

      def format(object)
        text = prepare_for_inspection(object).inspect
        limit = max_formatted_output_length
        return text if limit.nil? || text.length < limit

        head = text[0..(limit / 2)].sub(PARTIAL_ESCAPE_CODE, '')
        tail = text[(-limit / 2)..].sub(PARTIAL_ESCAPE_CODE, '')
        "#{head}#{ELLIPSIS}#{tail}"
      end

      def prepare_for_inspection(object) = prepare(object, [])

      private

      # `parents` holds the collections being rendered; one that contains itself is elided.
      def prepare(object, parents)
        case object
        when Array
          elide(object, parents, '[...]') { |inside| object.map { |element| prepare(element, inside) } }
        when Hash
          elide(object, parents, '{...}') { |inside| prepare_hash(object, inside) }
        when Symbol then object
        else inspected(object)
        end
      end

      def elide(collection, parents, marker)
        return InspectableItem.new(marker) if parents.any? { |parent| parent.equal?(collection) }

        yield [*parents, collection]
      end

      # An ordinary hash even of one that compares by identity, as upstream's: it asks its keys for their
      # `hash`, and shows equal ones once.
      def prepare_hash(hash, parents)
        sorted_pairs(hash).to_h { |key, value| [prepare(key, parents), prepare(value, parents)] }
      end

      def sorted_pairs(hash)
        return hash unless hash.each_key.all? { |key| key.is_a?(String) || key.is_a?(Symbol) }

        hash.sort_by { |key, _| key.to_s }
      end

      def inspected(object)
        return Inspected.new(object, object.strftime(TIME_FORMAT), :Time) if ::Time === object
        return inspected_other(object) unless defined?(::DateTime) && ::DateTime === object

        Inspected.new(object, inspect_date_time(object), :DateTime)
      end

      def inspect_date_time(object)
        defined?(::ActiveSupport) ? object.strftime(DATE_TIME_FORMAT) : object.inspect
      end

      def inspected_other(object)
        text = object.inspect
        if Support.is_a_matcher?(object) && object.respond_to?(:description)
          Inspected.new(object, object.description, :DescribableMatcher)
        elsif defined?(::Delegator) && ::Delegator === object
          Inspected.new(object, "#<#{object.class}(#{self.format(object.__send__(:__getobj__))})>", :Delegator)
        else
          Inspected.new(object, text, :InspectableObject)
        end
      rescue NoMethodError
        raise if text

        Inspected.new(object, "#<#{Support.class_of(object)}:#{address_of(object)}>", :UninspectableObject)
      end

      # Mimics what Kernel#inspect prints for an object that has none.
      def address_of(object)
        Kernel.format('%#016x', object.__id__ << 1)
      rescue NoMethodError
        '-'
      end
    end
  end
end
