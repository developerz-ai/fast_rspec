# frozen_string_literal: true

module FactoryBot
  # Named items; string and symbol names are the same name.
  class Registry
    include Enumerable

    attr_reader :name

    def initialize(name)
      @name = name
      @items = {}
    end

    def clear = @items.clear

    def each(&) = @items.values.uniq.each(&)

    def find(name)
      key = key_for(name)
      @items.fetch(key) do
        raise KeyError.new("#{@name} not registered: #{key.inspect}", receiver: @items, key: key)
      end
    end
    alias [] find

    def register(name, item) = @items[key_for(name)] = item

    def registered?(name) = @items.key?(key_for(name))

    private

    # Symbol#name is interned, so a lookup by symbol allocates nothing.
    def key_for(name) = name.is_a?(Symbol) ? name.name : name
  end
end
