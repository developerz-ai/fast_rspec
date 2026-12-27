# frozen_string_literal: true

# Writes one line of JSON for each Minitest result, on whatever Minitest that is. RSpec needs nothing like it: its own
# JSON formatter says as much. Loaded through RUBYOPT, so by every process of a suite. The first that reports a result
# is the one that counts: a Rakefile may load Minitest as well, and what a test starts has results of its own.
if ENV['TRY_RECORD'] && !ENV['TRY_RECORDED_BY']
  module TryRecorder
    def self.printable(value)
      return value.map { |item| printable(item) } if value.is_a?(Array)

      value.to_s.dup.force_encoding(Encoding::UTF_8).scrub
    end

    def record(result)
      ENV['TRY_RECORDED_BY'] ||= Process.pid.to_s
      if ENV['TRY_RECORDED_BY'] == Process.pid.to_s
        require 'json' # no sooner: Bundler, in whose process this is loaded too, has a version of it to choose
        failures = result.failures.map { |failure| [failure.result_label, failure.message] }
        name = "#{result.respond_to?(:klass) ? result.klass : result.class}##{result.name}"
        line = JSON.generate([name, result.result_code, failures].map { |value| TryRecorder.printable(value) })
        File.open(ENV.fetch('TRY_RECORD'), 'a') { |file| file.syswrite("#{line}\n") }
      end
      super
    end
  end

  watch = TracePoint.new(:end) do |event|
    next unless Module.instance_method(:name).bind_call(event.self) == 'Minitest::CompositeReporter'

    watch.disable
    event.self.prepend(TryRecorder)
  end
  # A `-r` of the command line comes before those of RUBYOPT, and may have loaded it.
  defined?(Minitest::CompositeReporter) ? Minitest::CompositeReporter.prepend(TryRecorder) : watch.enable
end
