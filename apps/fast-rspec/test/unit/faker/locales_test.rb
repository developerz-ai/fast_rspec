# frozen_string_literal: true

require 'json'
require 'open3'
require 'rbconfig'
require 'fast_rspec/batteries/faker'

class FakerLocalesTest < Minitest::Test
  LOCALES = FastRspec::Batteries::Faker::Locales
  LIB = File.expand_path('../../../lib', __dir__)

  def test_the_index_reaches_every_module_of_every_locale_file
    files = %w[en others].map { |name| "#{LIB}/fast_rspec/batteries/faker/locales/#{name}.json" }
    locales = files.map { |file| JSON.load_file(file, symbolize_names: true) }.reduce(:merge)

    assert_equal 59, locales.size
    locales.each do |locale, data|
      data[:faker].each { |name, value| assert_equal value, LOCALES.translate("faker.#{name}", locale: locale) }
    end
  end

  def test_a_locale_without_the_key_falls_back_to_english
    english = LOCALES.translate('faker.lorem.supplemental', locale: :en)

    assert_equal english, LOCALES.translate('faker.lorem.supplemental', locale: 'de-AT')
  end

  def test_missing_translations_and_unknown_locales_raise
    assert_includes error { Faker::Base.fetch('nope.at_all') }.message, 'en.faker.nope.at_all'
    unknown = error { LOCALES.translate('faker.name.prefix', locale: :xx) }

    assert_operator LOCALES::InvalidLocale, :===, unknown
  end

  def test_with_locale_accepts_a_locale_without_data
    english = LOCALES.translate('faker.name.prefix', locale: :en)

    assert_includes english, Faker::Base.with_locale(:xx) { Faker::Name.prefix }
  end

  def test_a_plate_without_letters_still_gets_its_checksum
    Faker::Config.stub(:random, Random.new(1)) do
      assert_equal '6895RGFU', Faker::Base.with_locale(:es) { Faker::Vehicle.singapore_license_plate }
    end
  end

  def test_data_is_frozen_and_scalars_are_copies
    assert_predicate LOCALES.translate('faker.name.prefix', locale: :en), :frozen?
    refute_predicate Faker::Base.translate('faker.separator'), :frozen?
  end

  # As in a test that is the first to mention Faker.
  def test_the_words_are_read_whatever_a_test_has_stubbed
    words = ruby(<<~RUBY)
      require 'faker'
      [[File, %i[read binread]], [JSON, %i[parse load_file]]].each do |object, names|
        names.each { |name| object.define_singleton_method(name) { |*, **| raise "stubbed \#{name}" } }
      end
      $stdout.sync = true
      puts Faker::Name.name, Faker::Base.with_locale(:de) { Faker::Name.name }
      exit! true # without exit handlers, which find the stubs as well
    RUBY

    assert_equal 2, words.lines.size
  end

  def test_requiring_faker_loads_neither_i18n_nor_upstream
    features = ruby("require 'faker'; Faker::Name.name; Faker::Internet.email; puts $LOADED_FEATURES")
    foreign = features.lines(chomp: true).reject { |path| path.start_with?(LIB) }.grep(/i18n|faker/)

    assert_equal [], foreign
  end

  private

  def error
    yield
    nil
  rescue StandardError => e
    e
  end

  def ruby(code)
    output, status = Open3.capture2e(RbConfig.ruby, "-I#{LIB}/compat", "-I#{LIB}", '-e', code)

    assert_predicate status, :success?, output
    output
  end
end
