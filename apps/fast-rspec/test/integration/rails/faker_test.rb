# frozen_string_literal: true

require_relative 'helper'

# faker's data are locale files, of which those that load later win.
class RailsFakerTest < Minitest::Test
  include RailsAppHelper

  # With upstream's gems Bundler.require loads faker before the app has added its own, so a helper that
  # requires it once more, as many do, changes nothing.
  def test_locale_files_of_the_app_win
    in_app('test/faker_helper.rb' => "require 'test_helper'\nrequire 'faker'\n",
           'config/locales/faker.de.yml' => "de:\n  faker:\n    name:\n      first_name: [Uwe]\n",
           'config/locales/en.yml' => "en:\n  time:\n    formats:\n      us: 'APP %Y'\n",
           'test/faker_test.rb' => <<~RUBY) do
             require ENV['REQUIRED'] ? 'faker_helper' : 'test_helper'
             class FakerTest < ActiveSupport::TestCase
               test('data') { assert_equal %w[Uwe Uwe], I18n.with_locale(:de) { Array.new(2) { Faker::Name.first_name } } }
               test 'formats' do
                 assert_kind_of String, Faker::Name.name
                 assert_equal 'APP 2024', I18n.l(Time.utc(2024), format: :us)
               end
             end
           RUBY
      [nil, '1'].each do |required|
        assert_output(rails('test', env: { 'REQUIRED' => required }), /2 runs, 3 assertions, 0 failures, 0 errors/)
      end
    end
  end
end
