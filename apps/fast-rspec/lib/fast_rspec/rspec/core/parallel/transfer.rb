# frozen_string_literal: true

module RSpec
  module Core
    module Parallel
      # Makes values fit to be sent to the parent process. Exceptions are taken apart, as they
      # may refer to anything, and rebuilt to look the same to formatters.
      module Transfer
        PLAIN = [NilClass, TrueClass, FalseClass, Numeric, String, Symbol].freeze
        AGGREGATE = %i[failures other_errors all_exceptions].freeze
        AGGREGATE_DETAILS = %i[aggregation_metadata aggregation_block_label summary exception_count_description].freeze

        # An exception from another process.
        module Restored
          def restore(parts)
            parts[:variables].each { |name, value| instance_variable_set(name, value) }
            @fast_rspec_parts = parts
            set_backtrace(parts[:backtrace]) if parts[:backtrace]
            self
          end

          def message = @fast_rspec_parts[:message]
          def to_s = message
          def detailed_message(**) = @fast_rspec_parts[:detailed_message]
          def cause = @fast_rspec_parts[:cause]

          # `dup` leaves the singleton class behind.
          def dup = super.extend(Restored)
        end

        # Several failures in one.
        module RestoredAggregate
          (AGGREGATE + AGGREGATE_DETAILS).each { |name| define_method(name) { @fast_rspec_parts[name] } }

          def dup = super.extend(RestoredAggregate)
        end

        class << self
          # The value itself if it can be sent, or else its description.
          def value(object)
            Marshal.dump(object)
            object
          rescue TypeError, ArgumentError
            object.inspect
          end

          def dump_exception(exception, seen = [])
            return if exception.nil? || seen.any? { |other| other.equal?(exception) }

            seen += [exception]
            parts = { class_name: exception.class.name, ancestors: exception.class.ancestors.filter_map(&:name),
                      variables: plain_variables(exception), message: message_of(exception),
                      detailed_message: message_of(exception, :detailed_message), backtrace: exception.backtrace,
                      cause: dump_exception(exception.cause, seen) }
            exception.is_a?(MultipleExceptionError::InterfaceTag) ? parts.merge(dump_aggregate(exception, seen)) : parts
          end

          def load_exception(parts)
            return unless parts

            aggregate = parts.key?(:all_exceptions)
            parts = parts.merge(cause: load_exception(parts[:cause]))
            parts.update(load_aggregate(parts)) if aggregate
            exception = class_for(parts).allocate.extend(Restored)
            exception.extend(RestoredAggregate) if aggregate
            exception.restore(parts)
          end

          private

          def message_of(exception, method = :message)
            exception.public_send(method).to_s
          rescue Exception => e # rubocop:disable Lint/RescueException -- as ExceptionPresenter words it
            "A #{exception.class} for which `exception.message.to_s` raises #{e.class}."
          end

          # What the exception's own readers return, if it is safe to copy to another process.
          def plain_variables(exception)
            exception.instance_variables.to_h { |name| [name, exception.instance_variable_get(name)] }
                     .select { |_name, value| PLAIN.any? { |type| value.is_a?(type) } }
          end

          # The three lists hold the same exceptions: sent once, the others as positions.
          def dump_aggregate(exception, seen)
            all = exception.all_exceptions
            details = AGGREGATE_DETAILS.to_h { |name| [name, value(exception.public_send(name))] }
            details.merge(all_exceptions: all.map { |inner| dump_exception(inner, seen) },
                          failures: positions(exception.failures, all),
                          other_errors: positions(exception.other_errors, all))
          end

          def positions(exceptions, all)
            exceptions.filter_map { |exception| all.index { |other| other.equal?(exception) } }
          end

          def load_aggregate(parts)
            all = parts[:all_exceptions].map { |inner| load_exception(inner) }
            { all_exceptions: all, failures: all.values_at(*parts[:failures]),
              other_errors: all.values_at(*parts[:other_errors]) }
          end

          # A class that exists only in the worker is replaced by one with its name.
          def class_for(parts)
            name = parts[:class_name]
            found = name && exception_class(name)
            return found if found

            parent = parts[:ancestors].lazy.filter_map { |ancestor| exception_class(ancestor) }.first
            Class.new(parent) { define_singleton_method(:name) { name } }
          end

          def exception_class(name)
            constant = Object.const_get(name)
            constant if constant.is_a?(Class) && constant <= Exception
          rescue NameError
            nil
          end
        end
      end
    end
  end
end
