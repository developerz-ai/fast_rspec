# frozen_string_literal: true

module FastRspec
  # Upstream gems that stay upstream, set up the way a suite would by hand. Everything here is
  # installed before the suite's own support files load, so whatever those say comes last and wins.
  # Nothing here may change what a test that passes today does: helpers can appear, but a queue
  # adapter or Sidekiq's mode stays as the project has it.
  #
  # Each wiring answers `applies?` (is the gem there; no side effects), `configured_by_user?` (did
  # something set it up already) and `install!(frontend)`, which may be called more than once.
  # `FastRspec.configuration.disable(:devise)` or FAST_RSPEC_DISABLE=devise turns one off.
  module Wiring
    autoload :Capybara,        'fast_rspec/wiring/capybara'
    autoload :Devise,          'fast_rspec/wiring/devise'
    autoload :OptionalHelpers, 'fast_rspec/wiring/optional_helpers'
    autoload :Shoulda,         'fast_rspec/wiring/shoulda'
    autoload :TimeHelpers,     'fast_rspec/wiring/time_helpers'

    NAMES = {
      time_helpers: :TimeHelpers, devise: :Devise, shoulda: :Shoulda, capybara: :Capybara
    }.freeze

    module_function

    # `frontend` is :rspec or :minitest.
    def install!(frontend)
      NAMES.each do |name, constant|
        next if FastRspec.configuration.disabled?(name)

        wiring = const_get(constant)
        next if !wiring.applies? || wiring.configured_by_user?

        wiring.install!(frontend)
        warn "fast_rspec: wired #{name}" if ENV['FAST_RSPEC_DEBUG'] == '1'
      end
    end
  end
end
