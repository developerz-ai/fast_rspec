# frozen_string_literal: true

module RSpec
  module Expectations
    # Switches `expect` and `should` on and off by defining and undefining them.
    module Syntax
      class << self
        # Usually BasicObject, so that `should` works on every object.
        def default_should_host = @default_should_host ||= ::Object.ancestors.last

        def warn_about_should!
          @warn_about_should = true
        end

        def warn_about_should_unless_configured(method_name)
          return unless @warn_about_should

          RSpec.deprecate(
            "Using `#{method_name}` from rspec-expectations' old `:should` syntax " \
            'without explicitly enabling the syntax',
            replacement: 'the new `:expect` syntax or explicitly enable `:should` with ' \
                         '`config.expect_with(:rspec) { |c| c.syntax = :should }`'
          )
          @warn_about_should = false
        end

        def enable_should(syntax_host = default_should_host)
          @warn_about_should = false if syntax_host == default_should_host
          return if should_enabled?(syntax_host)

          syntax_host.module_exec do
            def should(matcher = nil, message = nil, &)
              ::RSpec::Expectations::Syntax.warn_about_should_unless_configured(:should)
              ::RSpec::Expectations::PositiveExpectationHandler.handle_matcher(self, matcher, message, &)
            end

            def should_not(matcher = nil, message = nil, &)
              ::RSpec::Expectations::Syntax.warn_about_should_unless_configured(:should_not)
              ::RSpec::Expectations::NegativeExpectationHandler.handle_matcher(self, matcher, message, &)
            end
          end
        end

        def disable_should(syntax_host = default_should_host)
          return unless should_enabled?(syntax_host)

          syntax_host.module_exec { undef should, should_not }
        end

        def enable_expect(syntax_host = ::RSpec::Matchers)
          return if expect_enabled?(syntax_host)

          syntax_host.module_exec do
            def expect(value = ::RSpec::Expectations::ExpectationTarget::UndefinedValue, &block)
              unless block || ::RSpec::Expectations::ExpectationTarget::UndefinedValue.equal?(value)
                return ::RSpec::Expectations::ValueExpectationTarget.new(value)
              end

              ::RSpec::Expectations::ExpectationTarget.for(value, block)
            end
          end
        end

        def disable_expect(syntax_host = ::RSpec::Matchers)
          return unless expect_enabled?(syntax_host)

          syntax_host.module_exec { undef expect }
        end

        def should_enabled?(syntax_host = default_should_host) = syntax_host.method_defined?(:should)
        def expect_enabled?(syntax_host = ::RSpec::Matchers) = syntax_host.method_defined?(:expect)
      end
    end
  end
end
