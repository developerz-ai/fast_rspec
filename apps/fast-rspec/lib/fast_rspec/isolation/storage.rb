# frozen_string_literal: true

module FastRspec
  module Isolation
    # Active Storage's disk service writes under one root, which suites like to delete between
    # tests. Threads keep sharing it: the service is process-global and its keys are random.
    module Storage
      class << self
        def applies?
          defined?(::ActiveStorage) && Isolation.enabled?(:storage) && !configured_by_user? ? true : false
        end

        def configured_by_user? = ParallelizeSetup.mentions?(/ActiveStorage|active_storage/)

        def prepare = nil

        # Runs once the Blob model is loaded, which may well be in the middle of a test.
        def boot(id)
          return if Isolation.threads?

          ::ActiveSupport.on_load(:active_storage_blob) do
            service = self.service
            service.root = File.join(service.root, "w#{id}") if service.respond_to?(:root=)
          end
        end

        def release(_id) = nil
      end
    end
  end
end
