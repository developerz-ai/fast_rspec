# frozen_string_literal: true

require 'date'
require 'digest'
require 'json'
require 'time'

# Digests of what every generator returns for a fixed seed, clock and time zone. The committed
# digests come from the pinned upstream checkout, so test/unit/faker/golden_test.rb proves equal
# values without having upstream around. To rewrite them (needs i18n installed):
#
#   ruby test/oracles/faker/golden.rb
module FakerGolden
  FILE = File.expand_path('../../unit/faker/golden.json', __dir__)
  UPSTREAM = File.expand_path('../../../tmp/oracles/faker/lib/faker.rb', __dir__)
  LOCALES = %w[en de ja pt-BR ru].freeze
  SEEDS = [7, 42].freeze
  NOW = Time.utc(2026, 3, 31, 12)
  NOT_GENERATORS = %i[Base Base58 Char Config Deprecator Default UniqueGenerator VERSION].freeze
  # The first rounds differently between math libraries, the others return a Proc.
  EXCLUDED = %w[Faker::Number.normal Faker::Internet.private_net_checker Faker::Internet.reserved_net_checker].freeze

  # Calls with arguments, for the branches the bare ones miss.
  CALLS = {
    'Address' => ['zip_code(state_abbreviation: "CA")', 'full_address_as_hash(:city, :zip)'],
    'Alphanumeric' => ['alpha(number: 5..9)', 'alphanumeric(number: 20, min_alpha: 4, min_numeric: 3)'],
    'Bank' => ['iban(country_code: nil)'],
    'Barcode' => ['ean(13)'],
    'ChileRut' => ['full_rut(formatted: true)'],
    'Code' => ['isbn(base: 13)', 'ean(base: 8)'],
    'Color' => ['hex_color(:light)', 'hex_color(hue: 350, saturation: 0.4)'],
    'Commerce' => ['department(max: 5)', 'price(range: 0..10.0, as_string: true)'],
    'Company' => ['polish_register_of_national_economy(length: 14)', 'russian_tax_number(type: :individual)'],
    'Date' => ['between(from: "2014-09-23", to: "2015-09-25")',
               'on_day_of_week_between(day: :tuesday, from: "2023-01-01", to: "2023-02-01")'],
    'Hipster' => ['words(number: 300)', 'paragraph_by_chars(characters: 700)'],
    'IdNumber' => ['brazilian_citizen_number(formatted: true)', 'danish_id_number(formatted: true, gender: :male)'],
    'Internet' => ['email(name: "smith", separators: ["-"], domain: "gmail")', 'username(specifier: 5..8)',
                   'username(specifier: 20)', 'password(special_characters: true)', 'domain_name(subdomain: true)'],
    'Json' => ['add_depth_to_json(json: \'{"a":{"b":{"x":1,"y":2},"c":2}}\', width: 2)'],
    'Lorem' => ['words(number: 700)', 'sentence(supplemental: true, random_words_to_add: 4)'],
    'Number' => ['number(digits: 1)', 'decimal_part(digits: 2)', 'between(from: 1, to: 10)'],
    'String' => ['random(length: [5, (8..10)])'],
    'Time' => ['forward(days: 23, period: :morning, format: :us)'],
    'Travel::TrainStation' => ['name(region: "spain")'],
    'Types' => ['complex_rb_hash(number: 4)'],
    'Vehicle' => ['license_plate(state_abbreviation: "FL")'],
    'X' => ['tweet(include_media: true, include_user: true)']
  }.freeze

  class << self
    # { generator name => digest }
    def digests
      at_fixed_time do
        generators(Faker).to_h { |generator| [generator.to_s, Digest::SHA256.hexdigest(values(generator))[0, 16]] }
      end
    end

    private

    def generators(namespace)
      names = namespace.constants.sort
      names -= NOT_GENERATORS if namespace == Faker
      children = names.map { |name| namespace.const_get(name) }.grep(Class)
      children.reject { |child| child < Exception }.flat_map { |child| [child, *generators(child)] }
    end

    def values(generator)
      public_calls = generator.public_methods(false) - Faker::Base.public_methods(false)
      calls = public_calls.map(&:to_s).grep_v(/=\z/).sort + CALLS.fetch(generator.to_s.delete_prefix('Faker::'), [])
      calls = calls.map { |call| "#{generator}.#{call}" } - EXCLUDED
      calls.product(LOCALES, SEEDS).map { |call, locale, seed| "#{call} #{value(call, locale, seed)}\n" }.join
    end

    # Errors count by class only: without I18n, a missing translation has another class name.
    # What follows from the same generator shows that the call made the same number of draws.
    def value(call, locale, seed)
      Faker::Config.locale = locale
      Faker::Config.random = Random.new(seed)
      srand(seed)
      result = eval(call, binding, __FILE__, __LINE__) # rubocop:disable Security/Eval
      JSON.generate([result, Faker::Config.random.rand(1 << 30)])
    rescue ArgumentError
      'ArgumentError'
    end

    def at_fixed_time(&block)
      zone = ENV.fetch('TZ', nil)
      ENV['TZ'] = 'UTC'
      stub(Date, :today, NOW.to_date) { stub(Time, :now, NOW, &block) }
    ensure
      ENV['TZ'] = zone
      Faker::Config.locale = Faker::Config.random = nil
    end

    def stub(receiver, name, value)
      original = receiver.method(name)
      receiver.define_singleton_method(name) { value }
      yield
    ensure
      receiver.define_singleton_method(name, original)
    end
  end
end

if $PROGRAM_NAME == __FILE__
  require FakerGolden::UPSTREAM
  File.write(FakerGolden::FILE, "#{JSON.pretty_generate(FakerGolden.digests)}\n")
end
