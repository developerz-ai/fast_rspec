# frozen_string_literal: true

module FastRspec
  module Isolation
    # Active Storage's disk service writes under one root, which suites like to delete between
    # tests. Threads keep sharing it: the service is process-global and its keys are random.
    module Storage
      # Services named by an attachment (`service: :local`) are built when first asked for.
      module Registry
        def fetch(...) = Storage.isolate(super)
      end

      # What was stored before there were workers, along with rows that every clone has, is where
      # it was.
      module Fallback
        attr_accessor :fast_rspec_root

        def download(...) = with_shared_reads { super }
        def download_chunk(...) = with_shared_reads { super }
        def exist?(...) = with_shared_reads { super }

        def path_for(key)
          own = super
          return own unless Thread.current[:fast_rspec_storage_read]

          shared = own.sub(root, fast_rspec_root)
          File.exist?(own) || !File.exist?(shared) ? own : shared
        end

        private

        def with_shared_reads
          previous = Thread.current[:fast_rspec_storage_read]
          Thread.current[:fast_rspec_storage_read] = true
          yield
        ensure
          Thread.current[:fast_rspec_storage_read] = previous
        end
      end

      class << self
        def applies?
          defined?(::ActiveStorage) && Isolation.enabled?(:storage) && !configured_by_user? ? true : false
        end

        def configured_by_user? = ParallelizeSetup.mentions?(/ActiveStorage|active_storage/)

        def prepare = nil

        # Runs once the Blob model is loaded, which may well be in the middle of a test.
        def boot(id)
          return if Isolation.threads?

          @worker = id
          @isolated = {}.compare_by_identity
          ::ActiveSupport.on_load(:active_storage_blob) do
            Storage.isolate(service)
            services.singleton_class.prepend(Registry) if respond_to?(:services)
          end
        end

        def release(_id) = nil

        # The default service is also in the registry: each service moves once.
        def isolate(service)
          if service.respond_to?(:root=) && !@isolated.key?(service)
            @isolated[service] = true
            service.extend(Fallback).fast_rspec_root = service.root
            service.root = File.join(service.root, "w#{@worker}")
          end
          service
        end
      end
    end
  end
end
