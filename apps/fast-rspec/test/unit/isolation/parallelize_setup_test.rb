# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'tmpdir'

require 'fast_rspec/isolation'

# What a `parallelize_setup` block does is read from its source.
class ParallelizeSetupTest < Minitest::Test
  Isolation = FastRspec::Isolation

  # rubocop:disable Lint/InterpolationCheck -- source code, not text
  DATABASES = {
    'ActiveRecord::Base.establish_connection("app_test_#{worker}")' => true,
    'ActiveRecord::Base.establish_connection(config.merge(database: name))' => true,
    'ActiveRecord::Base.establish_connection' => false,
    'ActiveRecord::Base.establish_connection()' => false,
    'config._database = "app_test_#{worker}"' => true,
    'DB.opts[:database] += (worker + 1).to_s' => true, # from the README of minitest-parallel_fork
    'ActiveRecord::TestDatabases.create_and_load_schema(worker, env_name: "test")' => true,
    'Rails.application.load_seed if database == "x"' => false
  }.freeze

  REDIS = {
    '$redis = Redis.new(db: worker)' => true,
    'Redis.current.select(worker)' => true,
    'Sidekiq.configure_client { |config| config.redis = { db: worker } }' => true,
    'ENV["REDIS_URL"] = "redis://localhost:6379/#{worker}"' => true,
    'Resque.redis.namespace = "worker#{worker}"' => true,
    'Kredis.namespace = [Kredis.global_namespace, :test, worker].compact.join("-")' => false, # its own
    'Redis.current.flushdb' => false,
    'Sidekiq.redis { |connection| connection.call("FLUSHDB") }' => false
  }.freeze

  CACHE = {
    'Rails.cache = ActiveSupport::Cache.lookup_store(:file_store, "tmp/cache#{worker}")' => true,
    'Rails.application.config.cache_store = :file_store, "tmp/#{worker}"' => true,
    'Rails.cache.clear' => false
  }.freeze
  # rubocop:enable Lint/InterpolationCheck

  { DATABASES => Isolation::Databases, REDIS => Isolation::Redis, CACHE => Isolation::Cache }.each do |lines, resource|
    define_method(:"test_#{resource.name[/\w+\z/].downcase}") do
      found = lines.to_h { |line, _own| [line, configured?(resource, line) || false] }

      assert_equal(lines, found)
    end
  end

  def test_storage_distinguishes_rails_hooks_from_application_setup
    Dir.mktmpdir do |dir|
      stock = File.join(dir, 'active_storage/test_disk_services.rb')
      app = File.join(dir, 'test_helper.rb')
      FileUtils.mkdir_p(File.dirname(stock))
      write_setup_hook(stock, "require 'active_storage/service/disk_service'")
      write_setup_hook(app, <<~'RUBY'.strip)
        ActiveStorage::Blob.service.root = "tmp/custom-#{worker}"
      RUBY

      lib = File.expand_path('../../../lib', __dir__)
      output, status = Open3.capture2e(RbConfig.ruby, '-I', lib, '-rfast_rspec/base', '-e', storage_scan, stock, app)

      assert_predicate(status, :success?, output)
      assert_equal "false\ntrue\n", output
    end
  end

  def write_setup_hook(path, body)
    File.write(path, <<~RUBY)
      ActiveSupport::Testing::Parallelization.after_fork_hooks << proc do |worker|
        #{body}
      end
    RUBY
  end

  def storage_scan
    <<~RUBY
      module ActiveSupport
        module Testing
          module Parallelization
            def self.after_fork_hooks = @hooks ||= []
          end
        end
      end

      ARGV.each do |path|
        load path
        puts FastRspec::Isolation::Storage.configured_by_user?
      end
    RUBY
  end

  def configured?(resource, line)
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'hook.rb')
      File.write(file, "proc do |worker|\n  #{line}\nend\n")
      hook = eval(File.read(file), binding, file) # rubocop:disable Security/Eval -- what we have just written
      Isolation::ParallelizeSetup.stub(:sources,
                                       [Isolation::ParallelizeSetup.send(:block_source, *hook.source_location)]) do
        resource.configured_by_user?
      end
    end
  end
end
