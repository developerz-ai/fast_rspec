# frozen_string_literal: true

module FastRspec
  # Loads in the parent what every worker would otherwise load for itself: forked workers then
  # share it, memory included. Not the whole app: that made runs of a few files slower and full
  # ones no faster, and where it pays, in CI, Rails' own `config.eager_load` does it.
  module RailsWarmUp
    module_function

    # Registered before the isolation layer, which closes the connections this may open.
    def install! = Runner::Hooks.on(:before_fork, :rails) { |_workers, seconds| run(seconds) }

    # `seconds` is what the models may take: there can be hundreds, for tests that use a few.
    def run(seconds)
      return if FastRspec.configuration.disabled?(:warm_up) || !::Rails.application&.initialized?

      step('routes') { ::Rails.application.routes.named_routes.names }
      step('translations') { ::I18n.eager_load! }
      step('models') { warm_models(now + seconds) } if defined?(::ActiveRecord::Base)
    end

    # The columns of the models loaded so far, and the methods made from them. The rest is for the workers.
    def warm_models(deadline)
      ::ActiveRecord::Base.descendants.each do |model|
        break if now > deadline

        model.define_attribute_methods if !model.abstract_class? && model.table_exists?
      end
    end
    private_class_method :warm_models

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    private_class_method :now

    # Code that cannot be loaded matters to the tests that use it. They will say so.
    def step(name)
      yield
    rescue StandardError, LoadError => e
      warn "fast_rspec: could not warm up #{name}: #{e.class}: #{e.message}" if ENV['FAST_RSPEC_DEBUG'] == '1'
    end
    private_class_method :step
  end
end
