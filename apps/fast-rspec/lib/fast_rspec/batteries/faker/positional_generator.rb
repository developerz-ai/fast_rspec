# frozen_string_literal: true

# Builds a string from positioned parts, where a part may be computed from others, named, that
# are generated before it. `Faker::Base.generate(:string) { |g| … }` is the way in.
class PositionalGenerator
  Part = Struct.new(:position, :name, :deps, :value)
  private_constant :Part

  def initialize(as_type, &block)
    @builder = Builder.new(as_type)
    @block = block
  end

  def generate
    @block.call(@builder)
    @builder.build
  end

  # Collects the parts, then generates them. Each part's `value` takes its dependencies' values.
  class Builder
    attr_reader :as_type

    def initialize(as_type)
      @as_type = as_type
      @parts = []
    end

    # A number of `length` digits without leading zero, or one from any of `ranges`.
    def int(name: nil, length: 1, ranges: nil)
      ranges ||= [(10**(length - 1))..((10**length) - 1)]
      add(name) { Faker::Base.rand(Faker::Base.sample(ranges)) }
    end

    # `length` picks, each from any of `ranges`.
    def letter(name: nil, length: 1, ranges: ['a'..'z', 'A'..'Z'])
      add(name) { Array.new(length) { pick(ranges) }.join }
    end

    def lit(value, name: nil) = add(name) { value }

    # Whatever the block returns; it receives the values of the parts named in `deps`.
    def computed(name: nil, deps: [], &) = add(name, deps, &)

    # One of the parts the block describes.
    def oneof(name: nil)
      add(name) do
        choices = Choices.new
        yield choices
        builder = Builder.new(as_type)
        Faker::Base.sample(choices.calls).call(builder)
        builder.build
      end
    end

    def group(name: nil)
      add(name) do
        builder = Builder.new(as_type)
        yield builder
        builder.build
      end
    end

    def build
      values = generate_parts
      raise ArgumentError, "unknown return type: #{as_type}" unless as_type == :string

      values.sort_by { |part, _value| part.position }.map(&:last).join
    end

    private

    def add(name, deps = [], &value) = @parts << Part.new(@parts.size, name, deps, value)

    def pick(ranges)
      return Faker::Base.sample(Faker::Base::Letters) unless ranges

      range = Faker::Base.sample(ranges)
      raise ArgumentError, "unsupported range type: #{range.inspect}" unless range.is_a?(Enumerable)

      Faker::Base.sample(range.to_a)
    end

    def generate_parts
      waves.reverse_each.with_object([]) do |wave, generated|
        wave.each do |part|
          inputs = generated.filter_map { |other, value| value if part.deps.include?(other.name) }
          generated << [part, part.value.call(*inputs)]
        end
      end
    end

    # The parts nothing depends on, followed by the dependencies of each wave. Generating them
    # last wave first is what fixes the order of the random draws.
    def waves
      needed = @parts.flat_map { |part| part.deps.map { |name| named(name) } }
      waves = [@parts - needed]
      seen = waves.first.dup
      waves.each do |wave|
        wave.each do |part|
          found = part.deps.map { |name| named(name) } - seen
          seen.concat(found)
          waves << found if found.any?
        end
      end
    end

    def named(name)
      @parts.find { |part| part.name == name } || raise(ArgumentError, "no part is named #{name.inspect}")
    end
  end

  # Records the builder calls `oneof` chooses from.
  class Choices
    attr_reader :calls

    def initialize
      @calls = []
    end

    %i[int letter lit computed oneof group].each do |kind|
      define_method(kind) do |*args, **options, &block|
        @calls << ->(builder) { builder.public_send(kind, *args, **options, &block) }
      end
    end
  end
  private_constant :Choices
end
