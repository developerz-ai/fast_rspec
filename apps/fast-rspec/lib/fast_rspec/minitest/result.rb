# frozen_string_literal: true

module Minitest
  # What a reporter may ask of a finished test.
  module Reportable
    BASE_DIR = "#{Dir.pwd}/".freeze

    def passed? = !failure

    def skipped? = failure.is_a?(Skip)

    def error? = failures.any?(UnexpectedError)

    def result_code = failure ? failure.result_code : '.'

    def class_name = raise(NotImplementedError, 'subclass responsibility')

    def location
      where = " [#{failure.location.delete_prefix(BASE_DIR)}]" unless passed? || error?
      "#{class_name}##{name}#{where}"
    end
  end

  # A test's outcome without the test instance, which may hold sockets, procs and whole apps.
  # Safe to Marshal between processes.
  class Result < Runnable
    include Reportable

    runnables.delete(self) # a record, not something to run

    if Minitest.legacy_api?
      undef_method :marshal_dump
      undef_method :marshal_load
    end

    attr_accessor :klass, :source_location

    def self.from(runnable)
      new(runnable.name).tap do |result|
        result.klass = runnable.class.name
        result.assertions = runnable.assertions
        result.failures.concat(runnable.failures) unless runnable.failures.empty?
        result.time = runnable.time
        result.metadata = runnable.metadata if runnable.metadata?
        result.source_location = locate(runnable)
      end
    end

    def self.locate(runnable)
      runnable.method(runnable.name).source_location
    rescue NameError, TypeError
      ['unknown', -1]
    end
    private_class_method :locate

    def class_name = klass

    def to_s
      return location if passed?

      failures.map { |failure| "#{failure.result_label}:\n#{location}:\n#{failure.message}\n" }.join("\n")
    end
  end
end
