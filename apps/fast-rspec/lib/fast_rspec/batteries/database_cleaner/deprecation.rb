# frozen_string_literal: true

module DatabaseCleaner
  # Warns once per deprecated method.
  class Deprecator
    def initialize
      @warned = {}
    end

    def deprecate(method, message)
      return if @warned[method]

      @warned[method] = true
      $stderr.puts message # rubocop:disable Style/StderrPuts -- upstream prints even under -W0
    end
  end

  @deprecator = Deprecator.new

  def self.deprecate(message)
    @deprecator.deprecate(caller_locations(1, 1).first.base_label.to_sym, message)
  end
end
