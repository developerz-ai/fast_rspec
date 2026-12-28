# frozen_string_literal: true

require 'fileutils'

module PublicSuites
  class Unusable < StandardError; end

  # A project at its pinned commit, with a bundle, a home directory and servers of its own. There are two: one on the
  # project's test stack, one on ours.
  class Copy
    # This checkout, or a snapshot of it that nobody edits while it is judged.
    GEM = File.expand_path(ENV.fetch('TRY_GEM', '../..'), __dir__)
    # What a foreign suite gets to see of this machine: no token, no key, no setting of the developer's.
    PASSED_ON = %w[PATH LANG LC_ALL TERM USER RBENV_ROOT RBENV_VERSION XDG_RUNTIME_DIR DOCKER_HOST].freeze

    # Image, port, options of Docker, arguments of the server.
    IMAGES = {
      'postgres' => ['postgres:17-alpine', 5432,
                     %w[-e POSTGRES_HOST_AUTH_METHOD=trust --tmpfs /var/lib/postgresql/data], %w[-c fsync=off]],
      'pgvector' => ['pgvector/pgvector:pg18', 5432, %w[-e POSTGRES_HOST_AUTH_METHOD=trust --tmpfs /var/lib/postgresql],
                     %w[-c fsync=off]],
      'mysql' => ['mysql:8.4', 3306, %w[-e MYSQL_ALLOW_EMPTY_PASSWORD=1 --tmpfs /var/lib/mysql], []],
      'redis' => ['redis:8-alpine', 6379, [], []],
      'memcached' => ['memcached:1.6', 11_211, [], []]
    }.freeze
    READY = {
      'postgres' => %w[pg_isready -h 127.0.0.1], 'pgvector' => %w[pg_isready -h 127.0.0.1],
      'mysql' => %w[mysqladmin -h127.0.0.1 -uroot ping],
      'redis' => %w[redis-cli ping], 'memcached' => %w[true]
    }.freeze

    # What the doctor's report has, whatever it has found.
    DONE = /^fast_rspec \S+ on /

    GEMFILES = '{Gemfile,gems.rb}'

    # Suites that commit need an author.
    GIT_CONFIG = <<~TEXT
      [user]
        name = Test
        email = test@example.com
      [init]
        defaultBranch = main
    TEXT

    attr_reader :root, :stack

    def initialize(project, stack, base)
      @project = project
      @stack = stack
      @base = File.join(base, stack)
      @root = File.join(@base, 'code')
      @ports = Hash.new('0') # until the servers are up
    end

    # Where the Gemfile is, and where the suite is. A repository with several gems often has one Gemfile.
    def directory = File.join(root, @project.directory)
    def suite = File.join(root, @project.suite)

    def log(name) = File.join(@base, "#{name}.log")

    def prepared? = File.exist?(stamp) && File.read(stamp) == origin

    def bundle = File.join(@base, 'bundle')

    # Once for a commit; `--fresh` begins anew.
    def prepare
      return if prepared?

      FileUtils.rm_rf(@base)
      FileUtils.mkdir_p(home)
      File.write(File.join(home, '.gitconfig'), GIT_CONFIG)
      fetch
      change
      commit # `doctor --fix` leaves alone what is not committed
      take_bundle if stack == 'ours'
      sh('bundle', 'bundle', 'install')
      switch if stack == 'ours'
      commit
      File.write(stamp, origin)
    end

    # What `fast_rspec doctor --fix` said has to be done by hand.
    def left_to_do
      File.read(log('doctor'))[/^To do:\n((?:  .*\n)+)/, 1].to_s.lines(chomp: true).map do |line|
        line.sub(/\A  (- )?/, '')
      end
    end

    # With its servers, for the time of the block.
    def ready
      start_servers
      make_ready(@project.setup)
      yield
    ensure
      stop_servers
    end

    # As in `setup`, for what only one of several ways to run the suite needs.
    def make_ready(commands) = commands.each { |command| sh('setup', 'bash', '-c', command, directory: suite) }

    # Runs a command there. Returns whether it succeeded, the seconds it took and its exit status.
    def run(name, command, env = {}, directory: suite)
      from = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      pid = spawn(environment.merge(env), 'timeout', '--kill-after=30', @project.timeout.to_s, *command,
                  chdir: directory, unsetenv_others: true, in: File::NULL, out: [log(name), 'a'], err: %i[child out])
      status = Process.wait2(pid).last
      [status.success?, Process.clock_gettime(Process::CLOCK_MONOTONIC) - from, status.exitstatus]
    end

    # The files of the repository that a run has changed. They are as before afterwards, or the next run would fail.
    def restore
      changed = git_output('diff', '--name-only').split("\n")
      git('checkout', '--quiet', '--', '.') if changed.any?
      changed
    end

    private

    def stamp = File.join(@base, 'prepared')

    def origin = stack == 'ours' ? "#{@project.fingerprint} #{GEM}" : @project.fingerprint

    def home = File.join(@base, 'home')

    def environment
      ENV.slice(*PASSED_ON).merge(
        'HOME' => home, 'BUNDLE_PATH' => bundle,
        'BUNDLE_APP_CONFIG' => File.join(@base, 'bundle-config'),
        'BUNDLE_JOBS' => '4', 'CI' => nil, **@project.env.transform_values { |value| format(value, @ports) }
      ).compact
    end

    def sh(name, *command, directory: self.directory)
      succeeded, = run(name, command, directory: directory)
      raise Unusable, "`#{command.last(3).join(' ')}` failed: #{log(name)}" unless succeeded
    end

    def fetch
      FileUtils.mkdir_p(root)
      git('init', '--quiet')
      git('fetch', '--quiet', '--depth', '1', "https://github.com/#{@project.repository}", @project.sha)
      git('checkout', '--quiet', '--detach', 'FETCH_HEAD')
      git('submodule', 'update', '--quiet', '--init', '--depth', '1') if File.exist?(File.join(root, '.gitmodules'))
    end

    # Upstream's, with what it was resolved to: gems with extensions take minutes to build, once is enough.
    def take_bundle
      upstream = self.class.new(@project, 'upstream', File.dirname(@base))
      return unless upstream.prepared?

      lockfile = File.join(upstream.directory, 'Gemfile.lock')
      FileUtils.cp(lockfile, directory) if File.exist?(lockfile)
      system('cp', '-a', "#{upstream.bundle}/.", bundle, exception: true)
    end

    def change
      @project.changes.each { |command| sh('changes', 'bash', '-c', command) }
      return if Dir[File.join(directory, GEMFILES)].any?

      # Bundler would go on to the directories above, and take ours.
      raise Unusable, "no Gemfile in #{directory}: write one in `changes`"
    end

    def git(*command)
      pid = spawn(environment, 'git', *command, chdir: root, unsetenv_others: true, out: [log('git'), 'a'],
                                                err: %i[child out])
      raise Unusable, "git #{command.first} failed: #{log('git')}" unless Process.wait2(pid).last.success?
    end

    def commit = git('commit', '--quiet', '--all', '--no-verify', '--allow-empty', '--message', 'for the trial')

    # As the README says, but for where the gem comes from.
    def switch
      sh('switch', 'bundle', 'add', 'fast_rspec', '--path', GEM, '--group', 'development, test')
      # It fails if it leaves something to do: see `left_to_do`.
      run('doctor', %w[bundle exec fast_rspec doctor --fix], directory: directory)
      unless File.read(log('doctor')).match?(DONE)
        raise Unusable,
              "`fast_rspec doctor --fix` broke off: #{log('doctor')}"
      end

      @project.after_doctor.each { |command| sh('switch', 'bash', '-c', command) }
      sh('switch', 'bundle', 'install')
      git('--no-pager', 'diff')
    end

    def git_output(*command)
      IO.popen(environment, ['git', *command], chdir: root, unsetenv_others: true, &:read)
    end

    def start_servers
      @project.services.each do |service|
        image, port, options, arguments = IMAGES.fetch(service)
        docker('run', '-d', '--rm', '--name', container(service), '-p', "127.0.0.1::#{port}", *options, image,
               *arguments)
        @ports[service.to_sym] = docker('port', container(service), "#{port}/tcp")[/:(\d+)$/, 1]
        wait_for(service)
      end
    end

    def wait_for(service)
      180.times do
        return if system('docker', 'exec', container(service), *READY.fetch(service), out: File::NULL, err: File::NULL)

        sleep 0.5
      end
      raise Unusable, "#{service} did not get ready"
    end

    def stop_servers
      @project.services.each { |name| system('docker', 'rm', '-f', container(name), out: File::NULL, err: File::NULL) }
    end

    def container(service) = "fast_rspec-try-#{Process.pid}-#{stack}-#{service}"

    def docker(*command)
      output = IO.popen(['docker', *command], err: %i[child out], &:read)
      Process.last_status.success? ? output : raise(Unusable, "docker #{command.first}: #{output.strip}")
    end
  end
end
