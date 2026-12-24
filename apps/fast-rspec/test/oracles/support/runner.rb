# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'

module Oracles
  SUPPORT_DIR = __dir__
  # Preamble handed to every suite process via RUBYOPT: support/compat_shadow.rb
  # unshifts lib/compat onto $LOAD_PATH so our require paths shadow upstream.
  RUBYOPT_PREFIX = "-I#{SUPPORT_DIR} -rcompat_shadow".freeze

  # Verdicts: pass/fail are completed runs against a real compat adapter;
  # blocked is a run that could not verify compatibility (fetch, install,
  # timeout, crash or an inert placeholder); skip is an accepted, documented
  # non-gating skip. upstream_exit carries the upstream process status for a
  # completed run so a parsed totals line cannot hide a non-zero exit.
  PASS = 'pass'
  FAIL = 'fail'
  BLOCKED = 'blocked'
  SKIP = 'skip'
  COMPLETED_VERDICTS = [PASS, FAIL].freeze

  # `floor` is the pass count the suite reached before (test/oracles/<name>/.floor). A completed
  # run with failures still reads `fail`, but only falling below the floor gates: fewer passes
  # than before is a regression even when nothing failed, because examples went missing.
  # `gating` names what fails the run whatever the counts and the other suites: upstream's library
  # loaded in place of ours, a failed auxiliary suite, whose examples the floor does not count, or
  # a failed exit that no counted failure explains.
  Row = Struct.new(:name, :pin, :pass, :fail, :skip, :pct, :verdict, :reason, :upstream_exit, :floor, :gating,
                   keyword_init: true) do
    def regression?
      return true if gating
      return false unless COMPLETED_VERDICTS.include?(verdict)

      floor ? pass < floor : verdict == FAIL
    end
  end

  # Aggregate verdict and counts printed after the per-suite table. A run with
  # no completed suite is never reported as compatibility verification, even
  # when every unavailable suite is an accepted skip.
  class Summary
    def initialize(rows)
      @rows = rows
      @done = rows.count { |row| COMPLETED_VERDICTS.include?(row.verdict) }
      @blocked = rows.count { |row| row.verdict == BLOCKED }
    end

    def to_s
      "oracle summary: #{counts} - #{verdict}"
    end

    # A blocked suite may have lost examples, and nobody would know: it fails the run whatever the
    # others did. What may be missing is a skip, with its reason in skip.txt.
    def exit_status
      return 1 if @rows.any?(&:regression?)

      @blocked.zero? ? 0 : 2
    end

    private

    def counts
      parts = COMPLETED_VERDICTS + [BLOCKED, SKIP]
      values = parts.map { |verdict| "#{verdict}=#{@rows.count { |row| row.verdict == verdict }}" }
      "completed=#{@done} #{values.join(' ')}"
    end

    def verdict
      return 'no compatibility verification: all suites skipped' if @done.zero? &&
                                                                    @rows.all? { |row| row.verdict == SKIP }
      return 'no compatibility verification: all available executions blocked' if @done.zero?

      missing = ", not for the #{@blocked} blocked" if @blocked.positive?
      "compatibility verification completed for #{@done} suite(s)#{missing}"
    end
  end

  # test/oracles/<name>/.sha — the first entry is the pinned 40-hex upstream
  # commit (or `local <path>` to bypass version control entirely), an optional
  # `tag <ref>` line is the fetch fallback, `# `-lines are comments.
  class Pin
    SHA_PATTERN = /\A[0-9a-f]{40}\z/
    TAG_PATTERN = /\Atag (.+)\z/
    LOCAL_PATTERN = /\Alocal (.+)\z/

    attr_reader :sha, :tag

    def self.read(dir)
      lines = File.readlines(File.join(dir, '.sha'), chomp: true).map(&:strip)
      new(*parse(lines.reject { |line| line.empty? || line.start_with?('#') }))
    end

    def self.parse(entries)
      first = entries.first
      raise 'no pin line found' unless first

      local = first[LOCAL_PATTERN, 1]
      return [local, nil, true] if local

      raise "#{first.inspect} is not a 40-hex commit or `local <path>`" unless first.match?(SHA_PATTERN)
      raise "unexpected extra entry #{entries[2].inspect}" if entries[2]
      return [first, nil, false] unless entries[1]

      tagged(first, entries[1])
    end

    def self.tagged(first, fallback)
      ref = fallback[TAG_PATTERN, 1]
      raise "expected `tag <ref>` fallback, got #{fallback.inspect}" unless ref

      [first, ref, false]
    end

    def initialize(sha, tag, local)
      @sha = sha
      @tag = tag
      @local = local
    end

    def local? = @local
  end

  # Process plumbing: bounded spawns (the whole process group dies on timeout)
  # and captured subprocess output for the fetch steps.
  module Shell
    module_function

    # Runs cmd with stdout+stderr streamed into log; returns Process::Status,
    # or :timeout once the deadline passes.
    def run(env, cmd, chdir:, log:, timeout:)
      FileUtils.mkdir_p(File.dirname(log))
      File.open(log, 'w') do |io|
        pid = Process.spawn(env, *cmd, chdir: chdir, pgroup: true, in: '/dev/null', out: io, err: io)
        await(pid, timeout)
      end
    end

    def await(pid, timeout)
      waiter = Process.detach(pid)
      return waiter.value if waiter.join(timeout)

      kill_group(pid)
      waiter.join
      :timeout
    end

    def kill_group(pid)
      Process.kill('KILL', -pid)
    rescue Errno::ESRCH
      nil # it finished between the deadline and the kill
    end

    # Captures a subprocess; returns [success?, combined stdout+stderr, stripped].
    def capture(env, cmd)
      out, err, status = Open3.capture3(env, *cmd)
      [status.success?, "#{err}#{out}".strip]
    end

    # The log may not exist at all: a spawn that never started (or a command
    # that died before opening the log) leaves nothing to tail.
    def tail(path, limit = 200)
      return '' unless File.exist?(path)

      File.readlines(path, chomp: true).reverse_each.find { |line| !line.empty? }.to_s[0, limit]
    end

    def clip(text, limit = 200) = text.to_s[0, limit]
  end

  # Acquires the pinned upstream checkout: a `local <path>` pin is used as-is,
  # anything else is fetched from the pin's remote (tag fallback) into
  # tmp/oracles/<name>.
  class Fetch
    SCM = 'git'

    def initialize(name:, pin:, root:, env:)
      @name = name
      @pin = pin
      @root = File.expand_path(root)
      @env = env
    end

    # Returns [source, nil] on success or [nil, reason] when no checkout can be acquired.
    def checkout
      return [nil, "local pin #{@pin.sha} is not a directory"] if @pin.local? && !File.directory?(@pin.sha)
      return [@pin.sha, nil] if @pin.local?

      fetch_checkout
    end

    private

    def fetch_checkout
      cache = cache_dir
      return [cache, nil] if cached_head(cache) == @pin.sha

      FileUtils.rm_rf(cache)
      Shell.capture(@env, [SCM, 'init', '--quiet', cache])
      scm(cache, ['remote', 'add', 'origin', url])
      ok, err = scm(cache, ['fetch', '--depth', '1', '--quiet', 'origin', @pin.sha])
      ok, err = scm(cache, ['fetch', '--depth', '1', '--quiet', 'origin', tag_ref]) if !ok && @pin.tag
      return [nil, fetch_reason(err)] unless ok

      verify_checkout(cache)
    end

    def verify_checkout(cache)
      ok, err = scm(cache, %w[checkout --detach --quiet FETCH_HEAD])
      return [nil, "checkout failed: #{Shell.clip(err)}"] unless ok

      _ok, head = scm(cache, %w[rev-parse HEAD])
      return [nil, "fetched HEAD #{head} does not match pin #{@pin.sha}"] unless head == @pin.sha

      [cache, nil]
    end

    # A cached checkout whose HEAD matches the pin makes reruns offline-safe.
    def cached_head(cache)
      return unless File.file?(File.join(cache, '.git', 'HEAD'))

      ok, head = scm(cache, %w[rev-parse HEAD])
      head if ok
    end

    def fetch_reason(err)
      desc = "pin #{@pin.sha}"
      desc += " (tag #{@pin.tag})" if @pin.tag
      "fetch failed for #{desc}: #{Shell.clip(err)}"
    end

    def scm(dir, args) = Shell.capture(@env, [SCM, '-C', dir, *args])

    def cache_dir = File.join(@root, 'tmp', 'oracles', @name)

    def url = "https://github.com/#{Runner::REMOTES.fetch(@name)}"

    def tag_ref = "refs/tags/#{@pin.tag}"
  end

  # The shadowed require paths live in lib/compat. A file that only requires
  # fast_rspec is an inert placeholder: a suite passing through it proves
  # nothing about FastRspec compatibility. A missing lib/compat directory means
  # there are no adapters to inspect (offline fixtures), so the probe is inert.
  module Compat
    REQUIRE_LINE = /\Arequire ['"]fast_rspec['"]\z/
    # A newer major's suite sits beside the older one: minitest-6 tests lib/compat/minitest too.
    MAJOR_SUFFIX = /-\d+\z/

    module_function

    def placeholder_reason(name, root)
      dir = File.join(root, 'lib', 'compat')
      return nil unless File.directory?(dir)

      path = File.join(dir, "#{name.sub(MAJOR_SUFFIX, '').tr('-', '/')}.rb")
      return "compat adapter #{relative(path, root)} is missing" unless File.file?(path)
      return nil if implementation?(path)

      "compat adapter #{relative(path, root)} is an inert placeholder, not a compatibility implementation"
    end

    def implementation?(path)
      File.readlines(path, chomp: true).any? do |line|
        text = line.strip
        next false if text.empty? || text.start_with?('#') || REQUIRE_LINE.match?(text)

        true
      end
    end

    def relative(path, root) = path.delete_prefix("#{File.expand_path(root)}/")

    def block_reason(reason, counts, upstream_exit)
      pass, fail, skip = counts
      "#{reason}; upstream exit #{upstream_exit}; " \
        "upstream totals pass=#{pass}, fail=#{fail}, skip=#{skip}"
    end
  end

  # The failed tests in a log, as RSpec and Minitest list them. The end of it may not have them: a suite can be
  # several runs, of which the last is green.
  module Failures
    LISTED = /^ *(rspec .+ # .*)$|^ *\d+\) (?:Failure|Error):\n *(.+?)(?: \[[^\]]*:\d+\])?:$/

    def self.in(log) = File.read(log).scrub.scan(LISTED).flat_map(&:compact).uniq
  end

  # What sets the files of one Ruby implementation apart from another's: floors, lockfiles, logs
  # and results. CRuby's names have no suffix.
  module Engine
    def self.suffix(engine) = engine == 'ruby' ? '' : ".#{engine}"
  end

  # Runs one oracle: bundle-installs the overlay Gemfile, executes the run
  # script, classifies the outcome into a Row. Checkout, install and
  # crash/timeout failures classify as blocked unless skip.txt accepts them;
  # only counted run failures fail, and accepted skips never gate the status.
  class Suite
    GEM_KEYS = %w[GEM_HOME GEM_PATH RUBYLIB].freeze
    RESULT_LINE = /\AORACLE RESULT pass=(\d+) fail=(\d+) skip=(\d+)\z/
    # What a run script prints for each suite it runs beside the counted one that fails.
    AUXILIARY_LINE = /\AORACLE AUXILIARY FAILED (.+)\z/

    def initialize(name:, pin:, root:, env:, io:, engine:)
      @name = name
      @pin = pin
      @root = File.expand_path(root)
      @env = env
      @io = io
      @engine = engine
      @timeout = Integer(env.fetch('ORACLE_TIMEOUT', Runner::DEFAULT_TIMEOUT))
      @part = env['ORACLE_PART'].to_s[/.+/] # CI has an empty one for a suite without parts
      @floor = read_floor
    end

    def call
      @io.puts("==> #{@name} (#{@pin.sha})")
      @compat_reason = Compat.placeholder_reason(@name, @root)
      src, reason = Fetch.new(name: @name, pin: @pin, root: @root, env: @env).checkout
      return unavailable_row('fetch', reason) if reason

      blocked = install(src)
      return blocked if blocked

      finish(src)
    end

    private

    attr_reader :floor

    def install(src)
      log = output_path('-install.log')
      status = Shell.run(child_env(src), %w[bundle install], chdir: @root, log: log, timeout: @timeout)
      return nil if status.is_a?(Process::Status) && status.success?

      return unavailable_row('install', "bundle install timed out after #{@timeout}s (#{log})") if status == :timeout

      unavailable_row('install', "bundle install failed (exit #{status.exitstatus}): #{Shell.tail(log)} (#{log})")
    end

    def finish(src)
      log = output_path('.log')
      FileUtils.rm_f(leaks_path)
      script = File.join(oracle_dir, 'run')
      status = Shell.run(child_env(src, shadow: true), [script], chdir: @root, log: log, timeout: @timeout)
      counts, failed, last_line = read_log(log)
      # These fail the run however it ended: a leak is our defect, a failed auxiliary suite too.
      leak = leak_reason
      auxiliary = "auxiliary suite(s) failed: #{failed.join(', ')}" if failed.any? && !@compat_reason
      gating = leak || auxiliary
      return uncounted_row(log, status, last_line, gating) unless counts && status != :timeout

      gating ||= unexplained_exit(counts, status) unless @compat_reason
      @compat_reason ||= leak
      counted_row(counts, status, status.exitstatus, gating: gating)
    end

    def uncounted_row(log, status, last_line, gating)
      if status == :timeout
        return unavailable_row('timeout', "run timed out after #{@timeout}s (#{log})", gating: gating)
      end

      unavailable_row('run', "no ORACLE RESULT after #{ending(status)}: #{Shell.clip(last_line)}",
                      upstream_exit: status.exitstatus, gating: gating)
    end

    def ending(status) = status.signaled? ? "signal #{status.termsig}" : "exit #{status.exitstatus}"

    def counted_row(counts, status, upstream_exit, gating:)
      pass, fail, skip = counts
      # A placeholder cannot supply compatibility proof even when the upstream
      # suite exits zero and totals parse as a clean pass.
      attrs = { pass: pass, fail: fail, skip: skip, upstream_exit: upstream_exit, gating: gating }
      if @compat_reason
        reason = Compat.block_reason(@compat_reason, counts, upstream_exit)
        return row(attrs.merge(verdict: BLOCKED, reason: reason))
      end
      clean = status.success? && fail.zero?
      return row(attrs.merge(verdict: PASS, reason: (floor_note(pass) if floor && pass != floor))) if clean

      row(attrs.merge(verdict: FAIL, reason: failure_reason(pass, fail, status, gating)))
    end

    def failure_reason(pass, fail, status, gating)
      what = [("#{fail} failure(s)" if fail.positive?), (ending(status) unless status.success?)].compact.join(', ')
      [what, (floor_note(pass) if floor), gating].compact.join('; ')
    end

    # Counted failures below the floor are known ones; a failed exit beyond them is not, and
    # neither is a run that was killed, whose totals may not be its last word.
    def unexplained_exit(counts, status)
      return "the run was killed by signal #{status.termsig}" if status.signaled?

      'no counted failure explains the exit' if counts[1].zero? && !status.success?
    end

    def leaks_path = output_path('.leaks')

    def leak_reason
      return unless File.exist?(leaks_path)

      files = File.readlines(leaks_path, chomp: true).uniq
      "the suite loaded #{files.size} upstream library file(s) instead of ours, first #{files.first}"
    end

    def floor_note(pass)
      return "floor #{floor} held" if pass == floor
      return "regressed: #{floor} passed before" if pass < floor

      line = "line #{@part.to_i} of " if @part
      "above the floor of #{floor}: raise #{line}test/oracles/#{@name}/#{File.basename(floor_path)} to #{pass}"
    end

    # The .floor of a suite that is too long for one machine has a line for each part that its `run`
    # can be asked for (ORACLE_PART=1/2). A part is held to its own line, the whole suite to their sum.
    def read_floor
      return unless File.file?(floor_path)

      floors = File.readlines(floor_path, chomp: true).map { |line| Integer(line, 10) }
      return floors.sum unless @part

      parts = (1..floors.size).map { |number| "#{number}/#{floors.size}" }
      raise ArgumentError, "ORACLE_PART=#{@part}: #{@name} has #{parts.join(', ')}" unless parts.include?(@part)

      floors[parts.index(@part)]
    end

    def floor_path = File.join(oracle_dir, ".floor#{suffix}")

    # CRuby's floors are kept for every suite. Elsewhere nobody should take a run for a gate that is none.
    def missing_floor = ("no floor for #{@engine}" unless floor || suffix.empty?)

    # The last totals, the auxiliary suites that failed and the last line with text, in one pass
    # that keeps nothing else: a suite can print a lot before it times out.
    def read_log(log)
      counts = nil
      failed = []
      last = nil
      File.foreach(log, chomp: true) do |line|
        last = line unless line.empty?
        text = line.strip
        failed << text[AUXILIARY_LINE, 1] if text.match?(AUXILIARY_LINE)
        counts = text.match(RESULT_LINE).captures.map(&:to_i) if text.match?(RESULT_LINE)
      end
      [counts, failed, last]
    end

    def row(counts)
      pass = counts.fetch(:pass)
      fail = counts.fetch(:fail)
      skip = counts.fetch(:skip)
      verdict = counts.fetch(:verdict)
      # Rounded down: 100% means nothing failed.
      # Only a completed run has a meaningful pass rate. Blocked/skipped rows
      # keep their raw counts for diagnosis, but a rate there would claim
      # compatibility evidence the run never produced.
      pct = COMPLETED_VERDICTS.include?(verdict) ? (pass * 100.0 / (pass + fail + skip)).floor : nil
      reason = [counts.fetch(:reason), missing_floor].compact.join('; ')
      attrs = counts.merge(name: @name, pin: @pin.sha, pct: pct, floor: floor, reason: (reason unless reason.empty?))
      Row.new(**attrs)
    end

    # Only an explicit skip.txt entry makes an unavailable run non-gating.
    # Everything else is blocked and cannot be read as compatibility proof.
    def unavailable_row(stage, reason, upstream_exit: nil, gating: nil)
      documented = documented_skip("#{@name}:#{stage}")
      reason = "#{reason} — documented: #{documented}" if documented
      reason = "#{reason}; #{gating}" if gating
      row(pass: 0, fail: 0, skip: 0, verdict: documented ? SKIP : BLOCKED, reason: reason,
          upstream_exit: upstream_exit, gating: gating)
    end

    # skip.txt documents accepted skips as `<id> <reason> (<issue url>)`; a
    # matching entry is merged into the row so the printed reason carries it.
    def documented_skip(id)
      entry = skip_entries.find { |line| line.split.first == id }
      entry.split(' ', 2).last if entry&.include?(' ')
    end

    def skip_entries
      File.readlines(File.join(oracle_dir, 'skip.txt'), chomp: true)
          .map(&:strip)
          .reject { |line| line.empty? || line.start_with?('#') }
    end

    # The runner usually starts under `bundle exec rake`, whose RUBYOPT,
    # BUNDLE_* and BUNDLER_* point at the app's own bundle: unset them so the
    # overlay bundle stands alone. RubyGems requires ENV['BUNDLER_SETUP'] at
    # startup (rubygems.rb), so a leaked one activates the app's bundle in
    # every child - the install child then aborts before it installs anything,
    # because the overlay bundle is not installed yet. BUNDLE_GEMFILE is what
    # `bundle exec` inside the run script needs to find the overlay; shadow
    # adds the RUBYOPT preamble for the suite itself.
    def child_env(src, shadow: false)
      env = @env.each_with_object({}) do |(key, value), out|
        out[key] = inherited_bundle_key?(key) ? nil : value
      end
      GEM_KEYS.each { |key| env[key] = before_bundler(key) }
      env['RUBYOPT'] = RUBYOPT_PREFIX if shadow
      env['ORACLE_SRC'] = src
      env['ORACLE_LEAKS'] = leaks_path
      env['FAST_RSPEC_ROOT'] = @root
      env['ORACLE_NAME'] = @name
      env['XDG_CACHE_HOME'] = File::NULL # no run is to know anything of the last
      env['BUNDLE_GEMFILE'] = gemfile
      # A bundle of its own: in the machine's gems, the dev bundle or another oracle's bundle, our
      # `rspec` command would replace upstream's. The path keeps `/lib/ruby/` in it, which rspec's
      # backtrace filter looks for.
      env['BUNDLE_PATH'] = File.expand_path("../../tmp/bundle/oracle-#{@name}/lib", @root)
      env
    end

    # Bundler keeps the lockfile beside the Gemfile, and each implementation resolves to other gems.
    def gemfile
      overlay = File.join(oracle_dir, 'Gemfile')
      return overlay if suffix.empty?

      output_path('.gemfile').tap do |path|
        FileUtils.mkdir_p(tmp_dir)
        File.write(path, "eval_gemfile #{overlay.dump}\n")
      end
    end

    # With gems kept inside the repository `bundle exec` points these there, and Bundler itself,
    # which is not there, would be loaded from two places.
    def before_bundler(key)
      original = @env["BUNDLER_ORIG_#{key}"] || @env[key]
      original unless original == 'BUNDLER_ENVIRONMENT_PRESERVER_INTENTIONALLY_NIL'
    end

    def inherited_bundle_key?(key)
      key == 'RUBYOPT' || key.start_with?('BUNDLE_') || key.start_with?('BUNDLER_')
    end

    def suffix = Engine.suffix(@engine)

    def oracle_dir = File.join(@root, 'test', 'oracles', @name)

    def tmp_dir = File.join(@root, 'tmp', 'oracles')

    def output_path(ending) = File.join(tmp_dir, "#{@name}#{suffix}#{ending}")
  end

  # Discovers test/oracles/<name>/ dirs, runs each pinned suite and reports one
  # Row per suite. Exit 1 on a counted run failure, 2 when a suite is blocked,
  # 0 when all the others completed or are documented skips.
  class Runner
    # rspec releases from its monorepo (github.com/rspec/rspec): the split
    # repos are archived and stopped at 3.13.2/3.13.3, so the rspec oracles
    # pin a monorepo tag (rspec-core-v3.13.7, ...) and run the component
    # directory from that checkout.
    REMOTES = {
      'minitest' => 'minitest/minitest',
      'minitest-6' => 'minitest/minitest',
      'rspec-core' => 'rspec/rspec',
      'rspec-expectations' => 'rspec/rspec',
      'rspec-mocks' => 'rspec/rspec',
      'rspec-rails' => 'rspec/rspec-rails',
      'webmock' => 'bblimke/webmock',
      'webmock-6' => 'bblimke/webmock',
      'vcr' => 'vcr/vcr',
      'faker' => 'faker-ruby/faker',
      'database_cleaner' => 'DatabaseCleaner/database_cleaner',
      'simplecov' => 'simplecov-ruby/simplecov',
      'simplecov-1' => 'simplecov-ruby/simplecov',
      'factory_bot' => 'thoughtbot/factory_bot'
    }.freeze
    DEFAULT_TIMEOUT = 1800
    FILES = %w[.sha Gemfile run skip.txt].freeze
    # [column title, width, padding]; nil padding runs to the end of the line.
    TABLE = [
      ['oracle', 19, :ljust], ['pinned', 41, :ljust], ['pass', 5, :rjust], ['fail', 5, :rjust],
      ['skip', 5, :rjust], ['%', 5, :rjust], ['verdict', 8, :ljust], ['reason', 0, nil]
    ].freeze

    def initialize(app_root, env: ENV, io: $stdout, engine: RUBY_ENGINE)
      @root = File.expand_path(app_root)
      @env = env
      @io = io
      @engine = engine
      @timeout = resolve_timeout
    end

    def run(filter = nil)
      names = discover(filter)
      pins = names.to_h { |name| [name, checked_pin(name)] }
      rows = names.map { |name| suite(name, pins.fetch(name)).call }
      write_results(rows)
      summary = Summary.new(rows)
      print_table(rows, summary)
      summary.exit_status
    end

    private

    def resolve_timeout
      Integer(@env.fetch('ORACLE_TIMEOUT', DEFAULT_TIMEOUT))
    rescue ArgumentError, TypeError
      raise ArgumentError, 'ORACLE_TIMEOUT must be an integer number of seconds'
    end

    # The filter is a name, or several with spaces between them.
    def discover(filter)
      base = File.join(@root, 'test', 'oracles')
      names = Dir.children(base).select { |entry| oracle?(base, entry) }.sort
      return names unless filter

      wanted = filter.split
      abort "ORACLE=#{filter}: the suites are #{names.join(', ')}" if wanted.empty? || (wanted - names).any?
      wanted
    end

    # support/ holds the runner itself and the RUBYOPT shim — not an oracle.
    def oracle?(base, entry)
      entry != 'support' && File.directory?(File.join(base, entry))
    end

    def suite(name, pin)
      Suite.new(name: name, pin: pin, root: @root, env: @env, io: @io, engine: @engine)
    end

    def oracle_dir(name) = File.join(@root, 'test', 'oracles', name)

    def checked_pin(name)
      dir = oracle_dir(name)
      FILES.each do |file|
        abort "test/oracles/#{name}/#{file} is missing" unless File.file?(File.join(dir, file))
      end
      pin = read_pin(dir)
      abort "test/oracles/#{name}/run is not executable" unless File.executable?(File.join(dir, 'run'))
      abort "no REMOTES entry for test/oracles/#{name}" if !pin.local? && !REMOTES.key?(name)
      pin
    end

    def read_pin(dir)
      Pin.read(dir)
    rescue RuntimeError => e
      abort "#{dir}/.sha: #{e.message}"
    end

    def write_results(rows)
      FileUtils.mkdir_p(File.dirname(results_path))
      File.write(results_path, "#{JSON.pretty_generate(rows.map(&:to_h))}\n")
    end

    def results_path = File.join(@root, 'tmp', 'oracles', "results#{Engine.suffix(@engine)}.json")

    # With what failed in a suite that got worse, and the end of its log: on CI nobody has the file.
    def print_table(rows, summary)
      lines = rows.select(&:regression?).flat_map { |row| regression(row) }
      lines.push('', header)
      rows.each { |row| lines << table_row(row) }
      lines << summary.to_s
      lines << "#{rows.size} suites → #{results_path}"
      @io.puts(lines.join("\n"))
    end

    # bin/summarize looks for `Failed in` and what is indented below it.
    def regression(row)
      log = File.join(@root, 'tmp', 'oracles', "#{row.name}#{Engine.suffix(@engine)}.log")
      part = " ORACLE_PART=#{@env['ORACLE_PART']}" unless @env['ORACLE_PART'].to_s.empty?
      again = "  again: bin/rake test:oracles ORACLE=#{row.name}#{part}"
      return ['', "Failed in #{row.name}: #{row.reason}", again] unless File.exist?(log)

      last = File.readlines(log, chomp: true).last(60).map { |line| "    #{line.scrub}" }
      failures = Failures.in(log).first(50).map { |test| "  #{test}" }
      ['', "The end of #{row.name}'s log:", *last, '', "Failed in #{row.name}: #{row.reason}", again, *failures]
    end

    def header
      TABLE.map { |title, width, pad| pad ? title.public_send(pad, width) : title }.join(' ')
    end

    def table_row(row)
      cells = TABLE.zip(row_values(row)).map do |(_title, width, pad), value|
        pad ? value.to_s.public_send(pad, width) : value.to_s
      end
      cells.join(' ')
    end

    def row_values(row)
      [row.name, row.pin, row.pass, row.fail, row.skip, rate(row), row.verdict, row.reason.to_s]
    end

    # Blocked and skipped rows have no pass rate; an em dash says so without
    # claiming the 0% that would look like a completed, failing run.
    def rate(row) = row.pct ? "#{row.pct}%" : '—'
  end
end
