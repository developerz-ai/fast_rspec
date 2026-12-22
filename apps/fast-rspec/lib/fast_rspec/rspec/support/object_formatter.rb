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
        else InspectableItem.new(inspect_object(object))
        end
      end

      def elide(collection, parents, marker)
        return InspectableItem.new(marker) if parents.any? { |parent| parent.equal?(collection) }

        yield [*parents, collection]
      end

      def prepare_hash(hash, parents)
        sorted_pairs(hash).to_h { |key, value| [prepare(key, parents), prepare(value, parents)] }
      end

      def sorted_pairs(hash)
        return hash unless hash.each_key.all? { |key| key.is_a?(String) || key.is_a?(Symbol) }

        hash.sort_by { |key, _| key.to_s }
      end

      def inspect_object(object)
        if ::Time === object then object.strftime(TIME_FORMAT)
        elsif defined?(::DateTime) && ::DateTime === object then inspect_date_time(object)
        else inspect_other(object)
        end
      end

      def inspect_date_time(object)
        defined?(::ActiveSupport) ? object.strftime(DATE_TIME_FORMAT) : object.inspect
      end

      def inspect_other(object)
        text = object.inspect
        if Support.is_a_matcher?(object) && object.respond_to?(:description)
          object.description
        elsif defined?(::Delegator) && ::Delegator === object
          "#<#{object.class}(#{self.format(object.__send__(:__getobj__))})>"
        else
          text
        end
      rescue NoMethodError
        raise if text

        "#<#{Support.class_of(object)}:#{address_of(object)}>"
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
