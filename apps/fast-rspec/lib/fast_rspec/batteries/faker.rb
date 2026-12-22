# frozen_string_literal: true

# Time.parse, #to_json and these constants are there for any suite that loads upstream's.
require 'json'
require 'time'
autoload :Digest,       'digest'
autoload :OpenSSL,      'openssl'
autoload :Psych,        'psych'
autoload :SecureRandom, 'securerandom'
autoload :YAML,         'yaml'

require_relative 'faker/version'
require_relative 'faker/translations'
require_relative 'faker/config'
require_relative 'faker/base'

# Faker 3.8.0's public API. Generators load on first use; locale data loads per locale and module.
module Faker
  # Shared arithmetic, hidden from `Faker.constants`, which tools walk to list the generators.
  Checksums = FastRspec::Batteries::Faker::Checksums
  private_constant :Checksums

  {
    'base58' => %i[Base58],
    'char' => %i[Char],
    'deprecator' => %i[Deprecator],
    'unique_generator' => %i[UniqueGenerator],
    'generators/address' => %i[Address],
    'generators/bank' => %i[Bank Invoice],
    'generators/blockchain' => %i[Blockchain],
    'generators/books' => %i[Books],
    'generators/codes' => %i[Barcode ChileRut Code NationalHealthService VulnerabilityIdentifier],
    'generators/color' => %i[Color],
    'generators/commerce' => %i[Business Coin Commerce CryptoCoin Currency Finance Stripe Subscription],
    'generators/company' => %i[Company],
    'generators/creature' => %i[Creature],
    'generators/crypto' => %i[Crypto],
    'generators/culture' => %i[Ancient Artist Book ChuckNorris Cosmere DcComics Emotion Game GreekPhilosophers Kpop
                               Movie Quote SlackEmoji Sport Superhero Team Theater WorldCup Esport],
    'generators/date' => %i[Date Time],
    'generators/driving_licence' => %i[DrivingLicence InvalidStatePassed],
    'generators/fantasy' => %i[Fantasy],
    'generators/games' => %i[Games],
    'generators/id_number' => %i[IdNumber SouthAfrica],
    'generators/images' => %i[Avatar LoremFlickr Placeholdit],
    'generators/internet' => %i[Internet],
    'generators/japanese_media' => %i[JapaneseMedia],
    'generators/json' => %i[Json],
    'generators/locations' => %i[Locations],
    'generators/lorem' => %i[Hipster Lorem],
    'generators/markup' => %i[HTML Markdown],
    'generators/measurement' => %i[Measurement],
    'generators/movies' => %i[Movies],
    'generators/music' => %i[Music],
    'generators/omniauth' => %i[Omniauth],
    'generators/people' => %i[Blood Demographic Gender Hobby Job Name Nation PhoneNumber Relationship],
    'generators/primitives' => %i[Alphanumeric Boolean Number String Types],
    'generators/quotes' => %i[Quotes],
    'generators/religion' => %i[Religion],
    'generators/sports' => %i[Sports],
    'generators/tech' => %i[App Computer Device Drone ElectricalComponents File Hacker ProgrammingLanguage Source],
    'generators/things' => %i[Adjective Appliance Beer Camera Cannabis Coffee Compass Construction Default Dessert
                              Educator Food FunnyName House IndustrySegments Marketing Military Mountain
                              NatoPhoneticAlphabet Restaurant Science Space Tea University Verb],
    'generators/travel' => %i[Travel],
    'generators/tv_shows' => %i[TvShows],
    'generators/vehicle' => %i[Vehicle],
    'generators/x' => %i[X]
  }.each do |file, constants|
    constants.each { |constant| autoload constant, "#{__dir__}/faker/#{file}.rb" }
  end
end

# Upstream defines it at the top level, where user-written generators reach for it.
autoload :PositionalGenerator, "#{__dir__}/faker/positional_generator.rb"

FastRspec::Batteries::Faker::I18nBridge.attach_after_loaded_files
