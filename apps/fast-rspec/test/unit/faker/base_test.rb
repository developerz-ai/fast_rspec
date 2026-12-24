# frozen_string_literal: true

require 'timeout'
require 'fast_rspec/batteries/faker'

class FakerBaseTest < Minitest::Test
  class Custom < Faker::Base
    def self.code = bothify('??-###')

    def self.serial
      generate(:string) do |g|
        g.computed(name: :check, deps: %i[left right]) { |left, right| (left + right) % 10 }
        g.lit('-')
        g.int(name: :left, length: 2)
        g.oneof do |one|
          one.lit('x')
          one.group { |group| group.letter(ranges: ['A'..'C'], length: 2) }
        end
        g.int(name: :right, ranges: [100..199])
      end
    end
  end

  def test_user_defined_generators_use_the_base_helpers
    assert_operator Custom.code, :match?, /\A[A-Z]{2}-[1-9]\d\d\z/
    20.times do
      check, left, right = Custom.serial.match(/\A(\d)-(\d\d)(?:x|[ABC]{2})(1\d\d)\z/).captures.map(&:to_i)

      assert_equal (left + right) % 10, check
    end
  end

  # In text that is not ASCII, counting to each mark from the start would take minutes here.
  def test_long_templates_that_are_not_ascii
    filled = Timeout.timeout(30) { Custom.bothify('é#?' * 100_000) }

    assert_match(/\Aé[1-9][A-Z](?:é\d[A-Z])+\z/, filled)
    assert_equal 300_000, filled.size
  end

  def test_regexify_matches_the_expression
    postcode = /^(GIR 0AA|[A-PR-UWYZ]\d{1,2} ?\d[ABD-HJLN-UW-Z]{2})$/

    50.times { assert_operator Faker::Base.regexify(postcode), :match?, postcode }
  end

  def test_unique_forgets_only_when_cleared
    drawn = Array.new(6) { Faker::Base.unique.rand_in_range(1, 6) }

    assert_equal [1, 2, 3, 4, 5, 6], drawn.sort
    error = raised { Faker::Base.unique(50).rand_in_range(1, 6) }

    assert_operator Faker::UniqueGenerator::RetryLimitExceeded, :===, error
    Faker::UniqueGenerator.clear
    Faker::Base.unique.exclude(:rand_in_range, [1, 2], [1])

    assert_equal 2, Faker::Base.unique.rand_in_range(1, 2)
  ensure
    Faker::UniqueGenerator.clear
  end

  def test_config_belongs_to_the_thread_except_the_default_locale
    Faker::Config.locale = :de
    Faker::Config.random = Random.new(1)
    Faker::Config.default_locale = :fr

    assert_equal [:fr, Random], Thread.new { [Faker::Config.locale, Faker::Config.random] }.value
    assert_equal :de, Faker::Config.locale
  ensure
    Faker::Config.locale = Faker::Config.random = Faker::Config.default_locale = nil
  end

  def test_threads_agree_on_lazily_loaded_data
    [Faker::Name, Faker::Movies, Faker::Bank, PositionalGenerator] # see Wiring.load_generators
    names = Array.new(8) do
      Thread.new do
        Faker::Config.random = Random.new(3)
        Array.new(50) { [Faker::Name.name, Faker::Movies::Tron.quote, Faker::Bank.iban] }
      end
    end

    assert_equal 1, names.map(&:value).uniq.size
  end

  private

  def raised
    yield
    nil
  rescue StandardError => e
    e
  end
end
