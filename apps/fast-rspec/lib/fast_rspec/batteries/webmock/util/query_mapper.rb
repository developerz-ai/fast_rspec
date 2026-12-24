# frozen_string_literal: true

module WebMock
  module Util
    # Query strings to nested values and back, in the notations web frameworks use:
    #
    #   :subscript   a[b][]=1   { 'a' => { 'b' => ['1'] } }   the default
    #   :dot         a.b=1      { 'a' => { 'b' => '1' } }
    #   :flat        a[b]=1     { 'a[b]' => '1' }
    #   :flat_array  a=1&a=2    [['a', '1'], ['a', '2']]
    class QueryMapper
      NOTATIONS = %i[flat dot subscript flat_array].freeze

      class << self
        def query_to_values(query, options = {})
          return if query.nil?

          notation = options[:notation] || :subscript
          unless NOTATIONS.include?(notation)
            raise ArgumentError, "Invalid notation. Must be one of: [#{NOTATIONS.map(&:inspect).join(', ')}]."
          end

          pairs = decode_pairs(query)
          return pairs if notation == :flat_array

          values = pairs.each_with_object({}) { |(key, value), result| send(:"add_#{notation}", result, key, value) }
          values.transform_values { |value| lists_from_indexes(value) }
        end

        def values_to_query(values, options = {})
          return if values.nil?

          pairs = values.is_a?(Array) ? values : sorted_pairs(values)
          pairs.map { |key, value| to_query(Percent.encode(key), value, options) }.join('&')
        end

        def to_query(parent, value, options = {})
          flat = options[:notation] == :flat_array
          case value
          when Hash
            encoded = value.map { |key, nested| [Percent.encode(key), nested] }.sort_by(&:first)
            join_nested(parent, encoded, flat, options)
          when Array then join_nested(parent, value.each_with_index.map { |nested, i| [i, nested] }, flat, options)
          when nil then parent
          else "#{parent}=#{Percent.encode(value)}"
          end
        end

        private

        def join_nested(parent, pairs, flat, options)
          pairs.map { |key, nested| to_query(flat ? parent : "#{parent}[#{key}]", nested, options) }.join('&')
        end

        def decode_pairs(query)
          query.b.split('&').reject(&:empty?).map do |pair|
            key, value = pair.split('=', 2)
            [Percent.decode(key.to_s), value && Percent.decode(value.tr('+', ' '))]
          end
        end

        def sorted_pairs(values)
          raise TypeError, "Can't convert #{values.class} into Hash." unless values.respond_to?(:to_hash)

          pairs = values.to_hash.flat_map do |key, value|
            case value
            when [] then [["#{key}[]"]]
            when Array then value.map { |element| ["#{key}[]", element] }
            when Hash then value.map { |nested, element| ["#{key}[#{nested}]", element] }
            else [[key.to_s, value]]
            end
          end
          sort_if_comparable(pairs)
        end

        def sort_if_comparable(pairs)
          pairs.sort
        rescue NoMethodError, ArgumentError
          pairs
        end

        def add_flat(result, key, value)
          raise ArgumentError, "Key was repeated: #{key.inspect}" if result[key]

          result[key] = value
        end

        def add_dot(result, key, value)
          *parents, last = key.split('.')
          parents.inject(result) { |node, name| node[name] ||= {} }[last] = value
        end

        # "a[b][][c]" reads as a, then the list b, then c in that list's current element. After `a=1`,
        # which has no `a[b]`, that is a name like any other: left out, `a=1&a[b]=2` would pass for `a=1`.
        # WebMock 6.0.0 raises an IndexError.
        def add_subscript(result, key, value)
          names = subscripts(key)
          node = result
          names[0..-2].each_with_index do |(name, list), depth|
            holder = node
            node = descend(node, name, list, names.drop(depth))
            next if node

            holder = holder.last if holder.is_a?(Array)
            return left_out?(holder[name], *names[depth + 1]) ? result : result[key] = value
          end
          node.is_a?(Array) ? store_in_list(node, *names.last, value) : store_in_hash(node, *names.last, value)
        end

        # Of `x=5&x[5][]=1` upstream's specs expect the first alone: it finds the name of the list in the value.
        def left_out?(value, name, list) = list && value.is_a?(String) && value.include?(name)

        # In bytes, as keys need not be valid UTF-8. An empty key, as in `=1`, is one like any other; WebMock
        # 6.0.0 raises a NoMethodError.
        def subscripts(key)
          return [[key, false]] if key.empty?

          key.b.split(/(?=\[[^\[\]]+)/n).map do |part|
            [part.delete('[]').force_encoding(key.encoding), part.end_with?('[]')]
          end
        end

        def descend(node, name, list, names)
          holder = node.is_a?(Array) ? current_element(node, names) : node
          nested = holder[name]
          return nested if nested.is_a?(Hash) || nested.is_a?(Array)

          holder[name] = list ? [] : {} if nested.nil?
        end

        # The list's last element, or a new one when that has a value under these names already.
        def current_element(list, names)
          return list.last if list.last.is_a?(Hash) && !taken?(list.last, *names)

          list << {}
          list.last
        end

        def taken?(node, (name, list), *names)
          return false unless node.key?(name)

          nested = node[name]
          return true if names.empty?
          return taken?(nested, *names) if nested.is_a?(Hash)

          !nested.nil? && !(list && nested.is_a?(Array))
        end

        def store_in_list(node, name, list, value)
          current_element(node, [[name, list]])[name] = list ? [value] : value
        end

        def store_in_hash(node, name, list, value)
          return node[name] = value unless list

          node[name] = [node[name]].compact unless node[name].is_a?(Array)
          node[name] << value unless value.nil?
        end

        # "a[0]=x&a[1]=y" is a list written out with its indexes.
        def lists_from_indexes(value)
          return value.map { |element| lists_from_indexes(element) } if value.is_a?(Array)
          return value unless value.is_a?(Hash)

          nested = value.transform_values { |element| lists_from_indexes(element) }
          return nested if nested.empty? || !nested.each_key.all? { |key| key.b.match?(/\A\d+\z/) }

          nested.sort_by { |key, _| [key.to_i, key] }.map(&:last)
        end
      end
    end
  end
end
