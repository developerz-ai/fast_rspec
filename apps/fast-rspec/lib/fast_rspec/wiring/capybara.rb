# frozen_string_literal: true

module FastRspec
  module Wiring
    # Browser tests side by side: a server, a browser and a place for screenshots per worker,
    # and cuprite as the driver where it is the one in the bundle.
    module Capybara
      LOOPBACK = %w[localhost 127.0.0.1 [::1]].freeze
      private_constant :LOOPBACK

      # Loads cuprite when its driver is first built: suites may never open a browser, and
      # ferrum takes a while. Cuprite registers its driver as it loads, over the one the suite
      # (or we) registered under that name by then.
      module LazyCuprite
        def const_missing(name)
          return super unless name == :Cuprite

          registered = drivers[:cuprite]
          return super unless require('capybara/cuprite')

          register_driver(:cuprite, &registered) if registered
          const_get(name)
        end
      end

      module_function

      def applies? = defined?(::Capybara) || Detect.gem?('capybara') ? true : false

      # What is set by hand is looked at piece by piece.
      def configured_by_user? = false

      def install!(frontend)
        isolate_workers
        return configure(frontend) if defined?(::Capybara)
        return unless defined?(::ActiveSupport)

        # Suites without system tests never load it.
        ::ActiveSupport.on_load(:action_dispatch_system_test_case) { Wiring::Capybara.configure(:minitest) }
      end

      # All a suite outside Rails gets: the rest it has set up itself.
      def isolate_workers
        Runner::Hooks.on(:worker_boot, :capybara) { |id| enter_worker(id) unless Isolation.threads? }
        Runner::Hooks.on(:worker_exit, :capybara) { quit_browsers unless Isolation.threads? }
      end

      def configure(frontend)
        quiet_server
        use_cuprite(frontend) if Detect.gem?('cuprite')
      end

      # Puma announces every start, which every worker would do.
      def quiet_server
        return unless ::Capybara.server == ::Capybara.servers[:default] && Detect.gem?('puma')

        ::Capybara.server = :puma, { Silent: true }
      end
      private_class_method :quiet_server

      def use_cuprite(frontend)
        ::Capybara.extend(LazyCuprite)
        unless ::Capybara.drivers[:cuprite]
          ::Capybara.register_driver(:cuprite) { |app| ::Capybara::Cuprite::Driver.new(app, cuprite_options) }
        end
        return if Detect.gem?('selenium-webdriver')

        ::Capybara.javascript_driver = :cuprite if ::Capybara.javascript_driver == :selenium
        return unless frontend == :rspec && defined?(::RSpec::Rails::CapybaraSupport)

        ::RSpec::Rails::CapybaraSupport.system_driver = :cuprite, { options: cuprite_options }
      end
      private_class_method :use_cuprite

      # Chrome cannot sandbox itself as root, nor in most CI containers, whose /dev/shm is also
      # too small for it.
      def cuprite_options
        flags = { 'disable-dev-shm-usage' => nil }
        flags['no-sandbox'] = nil if ENV['CI'] || Process.uid.zero?
        { window_size: [1400, 1400], process_timeout: 15, headless: ENV['HEADLESS'] != 'false', browser_options: flags }
      end
      private_class_method :cuprite_options

      def enter_worker(id)
        return unless defined?(::Capybara)

        forget_parent_sessions
        move_server(id)
        ::Capybara.save_path = File.join(::Capybara.save_path, "w#{id}") if default_save_path?
      end
      private_class_method :enter_worker

      # A browser or server started before the fork belongs to the parent: its socket must not
      # be shared, and its server thread does not exist here.
      def forget_parent_sessions
        sessions.clear
        ::Capybara::Server.ports.clear if defined?(::Capybara::Server)
      end
      private_class_method :forget_parent_sessions

      # Without a fixed port every server finds a free one by itself. One from a `parallelize_setup`
      # block, which has run by now, is the worker's already.
      def move_server(id)
        port = ::Capybara.server_port
        return if port.nil? || Isolation::ParallelizeSetup.mentions?(/server_port/)

        ::Capybara.server_port = Isolation.port(port, id)
        ::Capybara.app_host = moved(::Capybara.app_host, port)
        allow_server(port) if defined?(::WebMock::Config)
      end
      private_class_method :move_server

      # A suite that blocks the network may have named the server's port as the exception, beside
      # other servers that have the same one.
      def allow_server(port)
        config = ::WebMock::Config.instance
        return unless config.allow

        hosts = [*LOOPBACK, ::Capybara.server_host, ::Capybara.app_host.to_s[%r{//(\[[^\]]+\]|[^/:]+)}, 1]].compact
        own = %r{\A(?:\w+://)?(?:#{Regexp.union(hosts)}):#{port}\b}
        config.allow = Array(config.allow).map { |place| own === place ? moved(place, port) : place } # rubocop:disable Style/CaseEquality -- not all are strings
      end
      private_class_method :allow_server

      def moved(address, port) = address&.sub(/:#{port}\b/, ":#{::Capybara.server_port}")
      private_class_method :moved

      # Set by capybara/rails, not by the suite.
      def default_save_path?
        path = ::Capybara.save_path
        path && defined?(::Rails.root) && path.to_s == ::Rails.root.join('tmp/capybara').to_s
      end
      private_class_method :default_save_path?

      # Workers leave without running at_exit, which is where drivers stop their browsers.
      def quit_browsers
        return unless defined?(::Capybara)

        sessions.each_value(&:quit)
        sessions.clear
      end
      private_class_method :quit_browsers

      # Capybara has no public way to list its sessions.
      def sessions = ::Capybara.__send__(:session_pool)
      private_class_method :sessions
    end
  end
end
