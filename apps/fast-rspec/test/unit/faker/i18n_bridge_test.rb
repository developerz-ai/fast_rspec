# frozen_string_literal: true

require 'open3'
require 'rbconfig'

# I18n is process-wide state, so each case gets a process of its own.
class FakerI18nBridgeTest < Minitest::Test
  LIB = File.expand_path('../../../lib', __dir__)

  def test_translations_the_app_adds_win
    assert_equal %w[Zed Ann], run_with_i18n(<<~RUBY)
      require 'i18n'
      require 'faker'
      I18n.backend.store_translations(:en, faker: { name: { prefix: ['Ann'] } }) if I18n.t('faker.name.prefix')
      File.write('en.yml', { 'en' => { 'faker' => { 'name' => { 'suffix' => ['Zed'] } } } }.to_yaml)
      prefix = Faker::Name.prefix
      I18n.load_path += [File.expand_path('en.yml')]
      puts Faker::Name.suffix, prefix
    RUBY
  end

  # Bundler.require has loaded upstream's before a Rails app adds its files. Ours comes with the first
  # mention, which may be after the app has used them.
  def test_files_of_a_rails_app_win_whenever_faker_loads
    assert_equal ['Zed', 'APP 2024', 'Zed', 'APP 2024'], run_with_i18n(<<~RUBY * 2)
      require 'i18n'
      module Rails; class Railtie; end; end
      File.write('en.yml', { 'en' => { 'faker' => { 'name' => { 'suffix' => ['Zed'] } },
                                       'time' => { 'formats' => { 'us' => 'APP %Y' } } } }.to_yaml)
      I18n.load_path |= [File.expand_path('en.yml')]
      I18n.t('faker')
      require 'faker'
      puts Faker::Name.suffix, I18n.l(Time.utc(2024), format: :us)
    RUBY
  end

  def test_i18n_loaded_after_faker_keeps_what_the_app_stored
    assert_equal %w[Zed yummy true], run_with_i18n(<<~RUBY)
      require 'faker'
      Faker::Name.name
      require 'i18n'
      File.write('en.yml', { 'en' => { 'faker' => { 'name' => { 'suffix' => ['Zed'] } } } }.to_yaml)
      I18n.load_path += [File.expand_path('en.yml')]
      I18n.t('faker')
      I18n.backend.store_translations(:en, faker: { chow: { taste: 'yummy' } })
      class Faker::Foodie < Faker::Base; flexible :chow; end
      puts Faker::Name.suffix, Faker::Foodie.taste, Faker::Name.name.is_a?(String)
    RUBY
  end

  def test_i18n_loaded_after_faker_keeps_overrides_of_faker_and_app_keys
    assert_equal %w[Mine Mine], run_with_i18n(<<~RUBY)
      require 'faker'
      Faker::Name.name
      require 'i18n'
      File.write('en.yml', { 'en' => { 'greeting' => 'File' } }.to_yaml)
      I18n.load_path += [File.expand_path('en.yml')]
      I18n.t('greeting')
      I18n.backend.store_translations(:en, greeting: 'Mine', faker: { name: { suffix: ['Mine'] } })
      puts Faker::Name.suffix, I18n.t('greeting')
    RUBY
  end

  def test_the_i18n_locale_applies_unless_config_names_one
    assert_equal ['+49', '+33'], run_with_i18n(<<~RUBY)
      require 'i18n'
      require 'faker'
      I18n.locale = :de
      puts Faker::PhoneNumber.country_code
      Faker::Config.locale = :fr
      puts Faker::PhoneNumber.country_code
    RUBY
  end

  # As in a test that is the first to mention Faker.
  def test_the_words_are_read_whatever_a_test_has_stubbed
    assert_equal %w[true true], run_with_i18n(<<~RUBY)
      require 'i18n'
      require 'faker'
      [[File, %i[read binread]], [JSON, %i[parse load_file]]].each do |object, names|
        names.each { |name| object.define_singleton_method(name) { |*, **| raise "stubbed \#{name}" } }
      end
      puts Faker::Name.name.is_a?(String), I18n.with_locale(:de) { Faker::Name.name }.is_a?(String)
    RUBY
  end

  def test_i18n_loaded_after_faker_gets_the_words_whatever_a_test_has_stubbed
    assert_equal %w[Zed true], run_with_i18n(<<~RUBY)
      require 'faker'
      Faker::Name.name
      require 'i18n'
      I18n.available_locales
      I18n.backend.store_translations(:en, faker: { name: { suffix: ['Zed'] } })
      File.define_singleton_method(:read) { |*, **| raise 'stubbed' }
      puts Faker::Name.suffix, Faker::Name.name.is_a?(String)
    RUBY
  end

  def test_a_template_may_name_a_class_outside_base
    assert_equal ['stored'], run_with_i18n(<<~'RUBY')
      require 'i18n'
      require 'faker'
      class Faker::PlainThing; end
      I18n.backend.store_translations(:en, faker: { a: '#{PlainThing.word}', plain_thing: { word: 'stored' } })
      puts Faker::Base.parse('a')
    RUBY
  end

  def test_an_i18n_autoload_nothing_used_is_left_alone
    assert_equal ['i18n_autoload_target'], run_with_i18n(<<~RUBY)
      Object.autoload(:I18n, 'i18n_autoload_target')
      require 'faker'
      Faker::Name.name
      puts Object.autoload?(:I18n)
    RUBY
  end

  private

  def run_with_i18n(code)
    require 'tmpdir'
    Dir.mktmpdir do |dir|
      output, status = Open3.capture2e(RbConfig.ruby, "-I#{LIB}/compat", "-I#{LIB}", '-ryaml', '-e', code, chdir: dir)
      # Only i18n itself missing, as each Ruby words it; a file of the bridge missing is a failure.
      skip if output.match?(/cannot load such file -- i18n(?: \(LoadError\))?$/)

      assert_predicate status, :success?, output
      output.lines(chomp: true)
    end
  end
end
