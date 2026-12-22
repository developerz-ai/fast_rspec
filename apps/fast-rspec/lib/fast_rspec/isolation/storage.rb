# frozen_string_literal: true

require 'fileutils'

module FastRspec
  module Isolation
    # Active Storage's disk service writes under one root, which suites like to delete between
    # tests. Threads keep sharing it: the service is process-global and its keys are random.
    module Storage
      # Services named by an attachment (`service: :local`) are built when first asked for.
      module Registry
        def fetch(...) = Storage.isolate(super)
      end

      # What was stored before there were workers, along with rows that every clone has. A worker
      # copies a file when it first asks for it, and may do to the copy what it likes.
      module Seeds
        def self.extended(service)
          root = File.expand_path(service.root)
          service.instance_exec do
            @fast_rspec_root = root
            @fast_rspec_deleted = {}
            @fast_rspec_prefixes = []
          end
        end

        def path_for(key)
          super.tap do |own|
            seed = fast_rspec_seed(own)
            fast_rspec_copy(seed, own) if !File.exist?(own) && File.file?(seed) && !fast_rspec_deleted?(seed)
          end
        end

        def delete(key)
          @fast_rspec_deleted[fast_rspec_seed(path_for(key))] = true
          super
        end

        def delete_prefixed(prefix)
          seeds = fast_rspec_seed(path_for(prefix))
          @fast_rspec_prefixes << (prefix.end_with?('/') ? "#{seeds}/" : seeds)
          super
        end

        private

        def fast_rspec_seed(own)
          File.join(@fast_rspec_root, File.expand_path(own).delete_prefix(File.expand_path(root)))
        end

        def fast_rspec_deleted?(seed)
          @fast_rspec_deleted.key?(seed) || @fast_rspec_prefixes.any? { |prefix| seed.start_with?(prefix) }
        end

        # In one step, for the server that a browser test talks to is a thread.
        def fast_rspec_copy(seed, own)
          FileUtils.mkdir_p(File.dirname(own))
          temporary = "#{own}.#{Process.pid}-#{Thread.current.object_id}"
          FileUtils.cp(seed, temporary)
          File.rename(temporary, own)
        end
      end

      class << self
        def applies?
          defined?(::ActiveStorage) && Isolation.enabled?(:storage) && !configured_by_user? ? true : false
        end

        def configured_by_user? = ParallelizeSetup.mentions?(/ActiveStorage|active_storage/)

        def prepare = @run = Isolation.token

        # Runs once the Blob model is loaded, which may well be in the middle of a test.
        def boot(id)
          return if Isolation.threads?

          @worker = id
          @isolated = {}.compare_by_identity
          Isolation.after_exit_handlers { FileUtils.rm_rf(@isolated.values) }
          ::ActiveSupport.on_load(:active_storage_blob) do
            Storage.isolate(service)
            services.singleton_class.prepend(Registry) if respond_to?(:services)
          end
        end

        def release(_id) = nil

        # The default service is also in the registry: each service moves once.
        def isolate(service)
          if service.respond_to?(:root=) && !@isolated.key?(service)
            own = File.join(service.root, "fast_rspec-#{@run}-w#{@worker}")
            FileUtils.rm_rf(own) # of the worker before it with this number, which may have been killed
            @isolated[service] = own
            service.extend(Seeds)
            service.root = own
          end
          service
        end
      end
    end
  end
end
