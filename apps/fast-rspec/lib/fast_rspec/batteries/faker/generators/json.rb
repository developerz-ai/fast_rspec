# frozen_string_literal: true

require 'json'

module Faker
  class Json < Base
    class << self
      # `options` name the generators for keys and values: { key: 'Name.first_name', value: … }.
      def shallow_json(width: 3, options: { key: 'Name.first_name', value: 'Name.first_name' })
        JSON.generate(build_shallow_hash(width, options))
      end

      # Replaces each innermost value of `json` with another shallow hash.
      def add_depth_to_json(json: shallow_json, width: 3,
                            options: { key: 'Name.first_name', value: 'Name.first_name' })
        hash = JSON.parse(json)
        hash.each_key { |key| add_hash_to_bottom(hash, [key], width, options) }
        JSON.generate(hash)
      end

      private

      def build_shallow_hash(width, options)
        width.times.each_with_object({}) do |_, hash|
          key = call_generator(options[:key])
          hash[key] = call_generator(options[:value])
        end
      end

      # Upstream accepts any expression here, arguments included: 'Number.number(digits: 3)'.
      def call_generator(expression)
        eval("::Faker::#{expression}", binding, __FILE__, __LINE__) # rubocop:disable Security/Eval
      end

      # `path` keeps the key of a hash it finished, so later siblings of a nested hash nest under
      # it instead of being replaced. That is upstream's output for three and more levels.
      def add_hash_to_bottom(hash, path, width, options)
        node = hash.dig(*path)
        if node.is_a?(::Hash)
          node.each_key { |key| add_hash_to_bottom(hash, path << key, width, options) }
        else
          *parents, last = path
          parent = parents.empty? ? hash : hash.dig(*parents)
          parent[last] = build_shallow_hash(width, options)
          path.pop
        end
      end
    end
  end
end
