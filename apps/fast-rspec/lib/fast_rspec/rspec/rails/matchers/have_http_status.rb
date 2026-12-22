# frozen_string_literal: true

module RSpec
  module Rails
    module Matchers
      # Accepts a code (404), Rack's name for one (:not_found) or a class of them (:success).
      module HaveHttpStatus
        def self.matcher_for_status(target)
          if GenericStatus::CODES.key?(target) then GenericStatus.new(target)
          elsif target.is_a?(Symbol) then SymbolicStatus.new(target)
          else NumericCode.new(target)
          end
        end

        # Reads the status of a Rails or Rack response, or of a Capybara session.
        class StatusMatcher < BaseMatcher
          def matches?(response)
            @actual = @wrong_type = nil
            if (code = status_of(response))
              @actual = code.to_i
              expected_code?(@actual)
            else
              @wrong_type = response.class if response # without one, upstream's message is about its status
              false
            end
          end

          def description = "respond with #{expected_status}"

          def failure_message
            wrong_type || "expected the response to have #{expected_status} but it was #{actual_status}"
          end

          def failure_message_when_negated
            wrong_type || "expected the response not to have #{expected_status} but it #{negated_detail}"
          end

          private

          def status_of(response)
            case response
            when ::ActionDispatch::Response, ::Rack::MockResponse then response.status
            else response.status_code if response.respond_to?(:status_code) && response.respond_to?(:response_headers)
            end
          end

          def expected_code?(code) = code == expected

          def actual_status = actual.inspect

          def negated_detail = 'did'

          def wrong_type
            "expected a response object, but an instance of #{@wrong_type} was received" if @wrong_type
          end
        end

        class NumericCode < StatusMatcher
          def initialize(code) = super(code.to_i)

          def description = "respond with numeric status code #{expected}"

          private

          def expected_status = "status code #{expected}"
        end

        class SymbolicStatus < StatusMatcher
          def initialize(name)
            @name = name
            super(Rack::Utils.status_code(name)) # raises for a name Rack does not know
          end

          private

          def expected_status = "status code #{label(@name, expected)}"

          def actual_status = label(Rack::Utils::SYMBOL_TO_STATUS_CODE.key(actual), actual)

          def label(name, code) = name ? "#{name.inspect} (#{code})" : code.to_s
        end

        class GenericStatus < StatusMatcher
          CODES = {
            error: 500..599, server_error: 500..599, success: 200..299, successful: 200..299,
            missing: 404..404, not_found: 404..404, redirect: 300..399
          }.freeze

          def self.valid_statuses = CODES.keys

          def initialize(type)
            raise ArgumentError, "Invalid generic HTTP status: #{type.inspect}" unless CODES.key?(type)

            super
          end

          private

          def expected_code?(code) = CODES[expected].cover?(code)

          def actual_status = actual.to_s

          def expected_status
            codes = CODES[expected]
            range = codes.one? ? codes.first : "#{codes.first / 100}xx"
            "#{expected == :error ? 'an' : 'a'} #{expected} status code (#{range})"
          end

          def negated_detail = "was #{actual}"
        end
      end

      def have_http_status(target)
        raise ArgumentError, 'Invalid HTTP status: nil' unless target

        HaveHttpStatus.matcher_for_status(target)
      end
    end
  end
end
