# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'json'
require 'open3'
require 'rbconfig'
require 'stringio'
require 'tmpdir'
require_relative '../oracles/support/runner'
require_relative '../oracles/support/totals'

# Offline coverage for the oracle runner: fake oracle dirs with `local <path>`
# pins, stub bundle/version-control scripts on PATH, and the real
# spawn/timeout/classification machinery in between. One file, several small
# classes, so each stays under the Metrics class budget.

module OracleScripts
  SHA = '819e9b5f873d7ab6d4edfeaed48542279367ff93'
  ALT_SHA = '555979f5bae76e83a52f166dd7060daf504c6177'

  PASS_SCRIPT = <<~SH
    #!/bin/sh
    echo "ORACLE RESULT pass=3 fail=0 skip=0"
  SH
  # A suite that fails but still prints a clean totals line: the runner must use
  # this exit status, not the parsed counts, to decide whether it passed.
  FAILED_WITH_TOTALS_SCRIPT = <<~SH
    #!/bin/sh
    echo "ORACLE RESULT pass=3 fail=0 skip=0"
    exit 2
  SH
  PLACEHOLDER_SCRIPT = <<~SH
    #!/bin/sh
    echo "ORACLE RESULT pass=3 fail=0 skip=0"
  SH
  FAIL_SCRIPT = <<~SH
    #!/bin/sh
    echo "ORACLE RESULT pass=1 fail=2 skip=1"
  SH
  CRASH_SCRIPT = <<~SH
    #!/bin/sh
    echo "upstream boom" >&2
    exit 1
  SH
  HANG_SCRIPT = <<~SH
    #!/bin/sh
    sleep 30
  SH
  ENV_SCRIPT = <<~SH
    #!/bin/sh
    {
      echo "RUBYOPT=$RUBYOPT"
      echo "ORACLE_SRC=$ORACLE_SRC"
      echo "ORACLE_NAME=$ORACLE_NAME"
      echo "FAST_RSPEC_ROOT=$FAST_RSPEC_ROOT"
      echo "BUNDLE_GEMFILE=$BUNDLE_GEMFILE"
      echo "BUNDLE_PATH=$BUNDLE_PATH"
      echo "BUNDLER_SETUP=$BUNDLER_SETUP"
    } > "$RUN_ENV_LOG"
    echo "ORACLE RESULT pass=1 fail=0 skip=0"
  SH
  # The runner usually starts under `bundle exec rake`: its RUBYOPT, BUNDLE_*
  # and BUNDLER_* point at the app's own bundle and must not reach the child.
  LEAKED_BUNDLE_ENV = {
    'RUBYOPT' => '-rbundler/setup',
    'BUNDLE_GEMFILE' => '/leaked/Gemfile',
    'BUNDLE_PATH' => '/leaked/bundle',
    'BUNDLER_SETUP' => '/leaked/bundler/setup'
  }.freeze

  BUNDLE_STUB = <<~SH
    #!/bin/sh
    printf '%s\n' "bundle $* BUNDLE_GEMFILE=$BUNDLE_GEMFILE RUBYOPT=$RUBYOPT BUNDLER_SETUP=$BUNDLER_SETUP" >> "$STUB_LOG"
    exit "${STUB_EXIT:-0}"
  SH
  # Fakes a checkout the way git does it: init creates the repo, fetch records
  # the object the remote served in FETCH_HEAD, checkout moves the ref it was
  # given to HEAD, rev-parse reads HEAD back - so the pin check sees what was
  # actually checked out, not what the runner meant to fetch. Every invocation
  # is logged so tests can assert call counts.
  # GIT_EXIT fails every command, GIT_SHA_FETCH_FAILS fails only the sha fetch
  # (the tag fallback still works), GIT_REV/GIT_TAG_REV are the shas the fake
  # remote serves, GIT_CHECKOUT_REF forces the checkout of another commit.
  SCM_STUB = <<~SH
    #!/bin/sh
    printf '%s\\n' "scm $*" >> "$GIT_LOG"
    if [ "$1" = "-C" ]; then dir="$2"; shift 2; else dir="."; fi
    if [ -n "${GIT_EXIT:-}" ] && [ "$GIT_EXIT" != "0" ]; then exit "$GIT_EXIT"; fi
    case "$1" in
      init) target="${3:-$dir}"; mkdir -p "$target/.git" ;;
      fetch)
        ref=""
        for arg in "$@"; do ref="$arg"; done
        case "$ref" in
          refs/tags/*)
            [ "${GIT_TAG_FETCH_FAILS:-0}" = "1" ] && exit 1
            printf '%s\\n' "${GIT_TAG_REV:-$GIT_REV}" > "$dir/.git/FETCH_HEAD"
            ;;
          *)
            [ "${GIT_SHA_FETCH_FAILS:-0}" = "1" ] && exit 1
            printf '%s\\n' "${GIT_REV:-$ref}" > "$dir/.git/FETCH_HEAD"
            ;;
        esac
        ;;
      checkout)
        ref=""
        for arg in "$@"; do ref="$arg"; done
        if [ -n "${GIT_CHECKOUT_REF:-}" ]; then
          printf '%s\\n' "$GIT_CHECKOUT_REF" > "$dir/.git/HEAD"
        elif [ "$ref" = "FETCH_HEAD" ] && [ -f "$dir/.git/FETCH_HEAD" ]; then
          cp "$dir/.git/FETCH_HEAD" "$dir/.git/HEAD"
        else
          printf '%s\\n' "$ref" > "$dir/.git/HEAD"
        fi
        ;;
      rev-parse) [ -f "$dir/.git/HEAD" ] && cat "$dir/.git/HEAD" ;;
    esac
    exit 0
  SH
  SKIP_TXT = <<~TXT
    # <id> <reason> (<issue url>)
    alpha:run frontends unimplemented (https://example.com/issue/42)
  TXT
end

class OracleFixtureTest < Minitest::Test
  include OracleScripts

  private

  # The bootstrap harness ships only assert/assert_equal/assert_includes/
  # refute_nil; these are its complements, same primitive style.
  def refute(cond, msg = 'expected falsy') = cond && raise(Minitest::Assertion, msg)

  def refute_includes(collection, obj)
    return unless collection.include?(obj)

    raise Minitest::Assertion, "expected #{obj.inspect} to be absent"
  end

  def assert_predicate(obj, predicate, msg = 'expected predicate to hold')
    assert(obj.public_send(predicate), msg)
  end

  def refute_predicate(obj, predicate, msg = 'expected predicate to fail')
    refute(obj.public_send(predicate), msg)
  end

  def refute_path_exists(path, msg = 'expected no file at path')
    File.exist?(path) && raise(Minitest::Assertion, msg)
  end

  def pin_error(dir)
    Oracles::Pin.read(dir)
    nil
  rescue RuntimeError => e
    e
  end

  def local_pin(root, name)
    dir = File.join(root, 'src', name)
    FileUtils.mkdir_p(dir)
    "local #{dir}\n"
  end

  def build_oracle(root, name, sha:, run:, skip_txt: "# no documented skips\n")
    dir = File.join(root, 'test', 'oracles', name)
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, '.sha'), sha)
    File.write(File.join(dir, 'Gemfile'), "# frozen_string_literal: true\nsource 'https://rubygems.org'\n")
    File.write(File.join(dir, 'run'), run)
    File.chmod(0o700, File.join(dir, 'run'))
    File.write(File.join(dir, 'skip.txt'), skip_txt)
    dir
  end

  # A bare checkout with only the required files: no upstream spec suite. The
  # runner must detect the placeholder and refuse to report it as a real run.
  def build_placeholder(root, name, run: PLACEHOLDER_SCRIPT)
    stub_dir = File.join(root, 'src', name)
    FileUtils.mkdir_p(stub_dir)
    compat_dir = File.join(root, 'lib', 'compat')
    FileUtils.mkdir_p(compat_dir)
    File.write(File.join(compat_dir, "#{name}.rb"), "# frozen_string_literal: true\nrequire 'fast_rspec'\n")
    File.write(File.join(stub_dir, 'README.md'), "# upstream #{name}\n")
    build_oracle(root, name, sha: "local #{stub_dir}\n", run: run)
  end

  # Returns [exit-status, parsed results.json rows, runner output].
  # `engine` is the Ruby the runner takes itself to be on, whatever runs this test.
  def run_runner(root, filter: nil, env: {}, bundle: BUNDLE_STUB, engine: 'ruby')
    stubs = File.join(root, 'bin')
    FileUtils.mkdir_p(stubs)
    write_stub(stubs, 'bundle', bundle)
    write_stub(stubs, 'git', SCM_STUB)
    io = StringIO.new
    runner = Oracles::Runner.new(root, env: base_env(root, stubs).merge(env), io: io, engine: engine)
    status = runner.run(filter)
    rows = JSON.parse(File.read(io.string[/ suites → (.+)$/, 1]))
    [status, rows, io.string]
  end

  def write_stub(dir, name, body)
    path = File.join(dir, name)
    File.write(path, body)
    File.chmod(0o700, path)
  end

  def base_env(root, stubs)
    {
      'PATH' => "#{stubs}:/usr/bin:/bin",
      'HOME' => root,
      'GIT_LOG' => File.join(root, 'git.log'),
      'STUB_LOG' => File.join(root, 'bundle.log'),
      'ORACLE_TIMEOUT' => '10'
    }.merge(LEAKED_BUNDLE_ENV)
  end

  # Runs the runner with the ENV object the Rakefile task uses, so the parent
  # env reaches the child the way it does in a real `bundle exec rake` run.
  def run_runner_with_env(root, overrides = {})
    stubs = File.join(root, 'bin')
    FileUtils.mkdir_p(stubs)
    write_stub(stubs, 'bundle', BUNDLE_STUB)
    write_stub(stubs, 'git', SCM_STUB)
    with_env(base_env(root, stubs).merge(overrides)) do
      io = StringIO.new
      status = Oracles::Runner.new(root, io: io, engine: 'ruby').run
      rows = JSON.parse(File.read(File.join(root, 'tmp', 'oracles', 'results.json')))
      [status, rows, io.string]
    end
  end

  def with_env(values)
    saved = values.keys.to_h { |key| [key, ENV.fetch(key, nil)] }
    values.each { |key, value| ENV[key] = value }
    yield
  ensure
    saved.each { |key, value| ENV[key] = value }
  end

  def fetch_count(root)
    File.readlines(File.join(root, 'git.log'), chomp: true).grep(/scm .*fetch/).size
  end

  def silence_stderr
    old = $stderr
    $stderr = StringIO.new
    yield
  ensure
    $stderr = old
  end
end

class OraclePinTest < OracleFixtureTest
  def test_pin_parses_sha_tag_and_comments
    Dir.mktmpdir do |root|
      dir = build_oracle(root, 'minitest', sha: "# fetched this run\n#{SHA}\ntag v5.27.0\n", run: PASS_SCRIPT)

      pin = Oracles::Pin.read(dir)

      assert_equal SHA, pin.sha
      assert_equal 'v5.27.0', pin.tag
      refute_predicate(pin, :local?, 'a 40-hex pin is not local')
    end
  end

  def test_local_pins_parse_with_no_tag
    Dir.mktmpdir do |root|
      pin = Oracles::Pin.read(build_oracle(root, 'fake', sha: "local #{root}\n", run: PASS_SCRIPT))

      assert_predicate(pin, :local?, 'a local line must parse as local')
      assert_equal root, pin.sha
      refute(pin.tag, 'local pins carry no tag')
    end
  end

  def test_untagged_pins_parse_the_commit_only
    Dir.mktmpdir do |root|
      pin = Oracles::Pin.read(build_oracle(root, 'webmock', sha: "#{ALT_SHA}\n", run: PASS_SCRIPT))

      assert_equal ALT_SHA, pin.sha
      refute(pin.tag, 'untagged pins parse with no tag')
    end
  end

  def test_pin_rejects_malformed_sha_files
    Dir.mktmpdir do |root|
      ['abc', "#{SHA}\noops", "#{SHA}\ntag v1\nextra", ''].each do |sha|
        dir = build_oracle(root, 'broken', sha: "#{sha}\n", run: PASS_SCRIPT)

        assert pin_error(dir), ".sha #{sha.inspect} must be rejected"
      end
    end
  end

  def test_discovers_oracle_dirs_and_excludes_support
    Dir.mktmpdir do |root|
      build_oracle(root, 'alpha', sha: local_pin(root, 'alpha'), run: PASS_SCRIPT)
      build_oracle(root, 'beta', sha: local_pin(root, 'beta'), run: PASS_SCRIPT)
      support = File.join(root, 'test', 'oracles', 'support')
      FileUtils.mkdir_p(support)
      File.write(File.join(support, 'runner.rb'), "# support, not an oracle\n")

      _status, rows, _output = run_runner(root)

      assert_equal(%w[alpha beta], rows.map { |row| row['name'] })
    end
  end

  def test_oracle_filter_runs_exactly_one
    Dir.mktmpdir do |root|
      build_oracle(root, 'alpha', sha: local_pin(root, 'alpha'), run: PASS_SCRIPT)
      build_oracle(root, 'beta', sha: local_pin(root, 'beta'), run: PASS_SCRIPT)

      status, rows, _output = run_runner(root, filter: 'beta')

      assert_equal 0, status
      assert_equal(%w[beta], rows.map { |row| row['name'] })
    end
  end

  def test_the_filter_takes_several_names
    Dir.mktmpdir do |root|
      %w[alpha beta gamma].each { |name| build_oracle(root, name, sha: local_pin(root, name), run: PASS_SCRIPT) }

      _status, rows, _output = run_runner(root, filter: 'alpha gamma')

      assert_equal(%w[alpha gamma], rows.map { |row| row['name'] })
    end
  end

  def test_unknown_oracle_filter_aborts
    Dir.mktmpdir do |root|
      build_oracle(root, 'alpha', sha: local_pin(root, 'alpha'), run: PASS_SCRIPT)

      exited = silence_stderr do
        run_runner(root, filter: 'alpha nope')
        false
      rescue SystemExit
        true
      end

      assert exited, 'unknown ORACLE filter must abort'
    end
  end
end

class OracleGuardsTest < OracleFixtureTest
  def test_missing_required_file_aborts
    Oracles::Runner::FILES.each do |file|
      Dir.mktmpdir do |root|
        dir = build_oracle(root, 'alpha', sha: local_pin(root, 'alpha'), run: PASS_SCRIPT)
        File.delete(File.join(dir, file))

        stderr = aborting_run(root)

        assert_includes stderr, "test/oracles/alpha/#{file} is missing"
      end
    end
  end

  def test_non_executable_run_script_aborts
    Dir.mktmpdir do |root|
      dir = build_oracle(root, 'alpha', sha: local_pin(root, 'alpha'), run: PASS_SCRIPT)
      File.chmod(0o600, File.join(dir, 'run'))

      stderr = aborting_run(root)

      assert_includes stderr, 'test/oracles/alpha/run is not executable'
    end
  end

  def test_invalid_oracle_timeout_raises_argument_error
    Dir.mktmpdir do |root|
      # 'soon' trips the ArgumentError rescue, nil the TypeError one: one contract.
      ['soon', nil].each do |timeout|
        assert_raise(ArgumentError, 'ORACLE_TIMEOUT must be an integer number of seconds') do
          Oracles::Runner.new(root, env: { 'ORACLE_TIMEOUT' => timeout })
        end
      end
    end
  end

  private

  def assert_raise(klass, message = nil)
    yield
  rescue klass => e
    assert_includes e.message, message if message
    e
  else
    raise Minitest::Assertion, "expected #{klass} to be raised"
  end

  # Runs the runner expecting a setup abort; returns the stderr it died with.
  def aborting_run(root)
    silence_stderr do
      run_runner(root)
      raise Minitest::Assertion, 'expected the runner to abort with SystemExit'
    rescue SystemExit
      $stderr.string
    end
  end
end

class OraclesRunnerTest < OracleFixtureTest
  def test_classification_matrix_pass_fail_and_crash_blocked
    Dir.mktmpdir do |root|
      build_oracle(root, 'alpha', sha: local_pin(root, 'alpha'), run: PASS_SCRIPT)
      build_oracle(root, 'beta', sha: local_pin(root, 'beta'), run: FAIL_SCRIPT)
      build_oracle(root, 'gamma', sha: local_pin(root, 'gamma'), run: CRASH_SCRIPT)

      status, rows, _output = run_runner(root)
      by_name = rows.to_h { |row| [row['name'], row] }

      assert_matrix(by_name, status)
    end
  end

  def assert_matrix(by_name, status)
    # A regression gates with 1, whatever else is blocked.
    assert_equal 1, status
    assert_pass_row(by_name.fetch('alpha'))
    assert_fail_row(by_name.fetch('beta'))
    assert_crash_blocked_row(by_name.fetch('gamma'))
  end

  def assert_pass_row(row)
    assert_equal 'pass', row['verdict']
    assert_equal 100, row['pct']
    assert_equal 0, row['upstream_exit']
    refute(row['reason'], 'a passing row has no reason')
  end

  def assert_fail_row(row)
    assert_equal 'fail', row['verdict']
    assert_equal 25, row['pct']
    assert_equal 0, row['upstream_exit']
    assert_equal '2 failure(s)', row['reason']
  end

  def assert_crash_blocked_row(row)
    assert_equal 'blocked', row['verdict']
    assert_includes row['reason'], 'no ORACLE RESULT after exit 1'
    assert_includes row['reason'], 'upstream boom'
    assert_equal 1, row['upstream_exit']
  end

  # FAIL_SCRIPT passes one example of four, PASS_SCRIPT all of its own.
  def test_only_falling_below_the_floor_gates
    { 1 => [0, 'floor 1 held'], 2 => [1, 'regressed: 2 passed before'], 0 => [0, 'raise test/oracles/beta'] }
      .each do |floor, (expected, note)|
        status, row = run_with_floor('beta', FAIL_SCRIPT, floor)

        assert_equal [expected, 'fail'], [status, row['verdict']]
        assert_includes row['reason'], note
      end
  end

  # Our defect, not the environment's: it fails the run even beside a suite that completed.
  def test_a_suite_that_loads_upstreams_own_library_is_blocked_and_fails_the_run
    Dir.mktmpdir do |root|
      build_oracle(root, 'beta', sha: local_pin(root, 'beta'), run: PASS_SCRIPT)
      script = "#{PASS_SCRIPT}\necho /src/lib/upstream.rb >> \"$ORACLE_LEAKS\"\n"
      build_oracle(root, 'alpha', sha: local_pin(root, 'alpha'), run: script)
      status, rows, = run_runner(root)
      alpha = rows.find { |row| row['name'] == 'alpha' }

      assert_equal [1, 'blocked'], [status, alpha['verdict']]
      assert_includes alpha['reason'], 'upstream library file(s) instead of ours, first /src/lib/upstream.rb'
    end
  end

  # A leak recorded by a run that never printed its totals.
  def test_a_leak_without_totals_fails_the_run
    Dir.mktmpdir do |root|
      build_oracle(root, 'beta', sha: local_pin(root, 'beta'), run: PASS_SCRIPT)
      script = "#!/bin/sh\necho /src/lib/upstream.rb >> \"$ORACLE_LEAKS\"\nexit 1\n"
      build_oracle(root, 'alpha', sha: local_pin(root, 'alpha'), run: script)
      status, rows, = run_runner(root)
      alpha = rows.find { |row| row['name'] == 'alpha' }

      assert_equal [1, 'blocked'], [status, alpha['verdict']]
      assert_includes alpha['reason'], 'upstream library file(s) instead of ours'
    end
  end

  # The floor counts the main suite's examples only; the webmock script marks the others.
  def test_a_failed_auxiliary_suite_fails_the_run_at_the_floor
    script = "#{FAIL_SCRIPT}echo 'ORACLE AUXILIARY FAILED bundle exec ruby -Itest test/test_webmock.rb'\nexit 1\n"
    status, row = run_with_floor('beta', script, 1, beside: PASS_SCRIPT)

    assert_equal [1, 'fail'], [status, row['verdict']]
    assert_includes row['reason'], 'floor 1 held'
    assert_includes row['reason'], 'auxiliary suite(s) failed: bundle exec ruby -Itest test/test_webmock.rb'
  end

  def test_a_failed_auxiliary_suite_fails_a_run_without_totals
    script = "#!/bin/sh\necho 'ORACLE AUXILIARY FAILED test/test_webmock.rb'\nexit 1\n"
    status, row = run_with_floor('beta', script, 1, beside: PASS_SCRIPT)

    assert_equal [1, 'blocked'], [status, row['verdict']]
    assert_includes row['reason'], 'auxiliary suite(s) failed: test/test_webmock.rb'
  end

  def test_a_run_killed_after_its_totals_fails_at_the_floor
    status, row = run_with_floor('beta', "#{FAIL_SCRIPT}kill -9 $$\n", 1, beside: PASS_SCRIPT)

    assert_equal [1, 'fail'], [status, row['verdict']]
    assert_includes row['reason'], '2 failure(s), signal 9; floor 1 held; the run was killed by signal 9'
  end

  # Known failures are counted ones: a failed exit without any is something else.
  def test_a_failed_exit_without_counted_failures_fails_the_run_at_the_floor
    status, row = run_with_floor('beta', FAILED_WITH_TOTALS_SCRIPT, 3, beside: PASS_SCRIPT)

    assert_equal [1, 'fail'], [status, row['verdict']]
    assert_includes row['reason'], 'no counted failure explains the exit'
  end

  # Counted failures at the floor are the known ones, whatever the exit.
  def test_counted_failures_at_the_floor_with_a_failed_exit_do_not_gate
    status, row = run_with_floor('beta', "#{FAIL_SCRIPT}exit 1\n", 1)

    assert_equal [0, 'fail'], [status, row['verdict']]
  end

  def test_a_suite_that_got_worse_shows_the_end_of_its_log
    script = "#!/bin/sh\necho 'rspec ./a_spec.rb:3 # a b'\necho 'ORACLE RESULT pass=1 fail=1 skip=0'\n"
    { 1 => false, 2 => true }.each do |floor, shown|
      output = output_with_floor(script, floor)

      assert_equal shown, output.include?("The end of beta's log:\n    rspec ./a_spec.rb:3 # a b\n"), output
    end
  end

  # Several runs make a suite, and what failed in an early one is not at the end of the log.
  def test_a_suite_that_got_worse_names_all_that_failed
    script = <<~SH
      #!/bin/sh
      printf '  1) Failure:\\nATest#test_a [x] [test/a_test.rb:3]:\\nno\\n\\n  2) Error:\\nBTest#test_b:\\nno\\n'
      echo 'rspec ./a_spec.rb:3 # a b'
      seq 100
      echo 'ORACLE RESULT pass=1 fail=3 skip=0'
    SH
    output = output_with_floor(script, 2, 'ORACLE_PART' => '')

    assert_includes output, <<~TEXT
      Failed in beta: 3 failure(s); regressed: 2 passed before
        again: bin/rake test:oracles ORACLE=beta
        ATest#test_a [x]
        BTest#test_b
        rspec ./a_spec.rb:3 # a b
    TEXT
  end

  def output_with_floor(script, floor, env = {})
    Dir.mktmpdir do |root|
      build_oracle(root, 'beta', sha: local_pin(root, 'beta'), run: script)
      File.write(File.join(root, 'test/oracles/beta/.floor'), "#{floor}\n")
      run_runner(root, env: env).last
    end
  end

  def test_missing_examples_are_a_regression_even_when_nothing_failed
    status, row = run_with_floor('alpha', PASS_SCRIPT, 1_000)

    assert_equal [1, 'pass'], [status, row['verdict']]
    assert_includes row['reason'], 'regressed'
  end

  # A suite in parts has a floor for each: one that lost examples must not hide behind the other.
  def test_a_part_is_held_to_its_own_line_of_the_floor
    script = "#!/bin/sh\necho \"ORACLE RESULT pass=${ORACLE_PART%/*} fail=0 skip=0\"\n"

    status, row = run_with_floor('alpha', script, "1\n9", env: { 'ORACLE_PART' => '1/2' })

    assert_equal [0, 1], [status, row['floor']]

    status, row = run_with_floor('alpha', script, "1\n9", env: { 'ORACLE_PART' => '2/2' })

    assert_equal [1, 9, 'regressed: 9 passed before'], [status, row['floor'], row['reason']]
    _status, row = run_with_floor('alpha', script, "1\n1", env: { 'ORACLE_PART' => '2/2' })

    assert_equal 'above the floor of 1: raise line 2 of test/oracles/alpha/.floor to 2', row['reason']
  end

  def test_the_whole_suite_is_held_to_the_sum_of_its_parts
    assert_equal 0, run_with_floor('alpha', PASS_SCRIPT, "1\n2").first
    assert_equal 1, run_with_floor('alpha', PASS_SCRIPT, "2\n2").first
  end

  # It would run the whole suite, or another share than the floor is for.
  def test_a_part_that_a_suite_does_not_have_is_refused
    error = assert_raises(ArgumentError) do
      run_with_floor('alpha', PASS_SCRIPT, "1\n2", env: { 'ORACLE_PART' => '1/3' })
    end

    assert_equal 'ORACLE_PART=1/3: alpha has 1/2, 2/2', error.message
    assert_raises(ArgumentError) { run_with_floor('alpha', PASS_SCRIPT, 3, env: { 'ORACLE_PART' => '1/2' }) }
  end

  # `beside`: the script of another oracle, `alpha`, in the same run.
  def run_with_floor(name, script, floor, beside: nil, env: {})
    Dir.mktmpdir do |root|
      build_oracle(root, 'alpha', sha: local_pin(root, 'alpha'), run: beside) if beside
      build_oracle(root, name, sha: local_pin(root, name), run: script)
      File.write(File.join(root, 'test/oracles', name, '.floor'), "#{floor}\n")
      status, rows, = run_runner(root, env: env)
      [status, rows.find { |row| row['name'] == name }]
    end
  end

  def test_all_blocked_runs_return_two
    Dir.mktmpdir do |root|
      build_oracle(root, 'gamma', sha: local_pin(root, 'gamma'), run: CRASH_SCRIPT)

      status, rows, _output = run_runner(root)

      assert_equal 2, status
      assert_equal 'blocked', rows[0]['verdict']
    end
  end

  def test_fetch_failure_blocks_and_falls_back_to_the_tag_ref
    Dir.mktmpdir do |root|
      build_oracle(root, 'minitest', sha: "#{SHA}\ntag v5.27.0\n", run: PASS_SCRIPT)

      status, rows, _output = run_runner(root, env: { 'GIT_EXIT' => '1' })
      row = rows[0]

      assert_equal 2, status
      assert_equal 'blocked', row['verdict']
      assert_tag_fallback(root, row)
    end
  end

  def assert_tag_fallback(root, row)
    reason = row['reason']

    assert_includes reason, 'fetch failed'
    assert_includes reason, SHA
    assert_includes reason, 'tag v5.27.0'
    fetches = File.readlines(File.join(root, 'git.log'), chomp: true).grep(/scm .*fetch/)

    assert_equal 2, fetches.size
    assert_includes fetches[0], SHA
    assert_includes fetches[1], 'refs/tags/v5.27.0'
  end

  def test_fetched_head_mismatching_the_pin_blocks
    Dir.mktmpdir do |root|
      build_oracle(root, 'minitest', sha: "#{SHA}\n", run: PASS_SCRIPT)

      status, rows, _output = run_runner(root, env: { 'GIT_REV' => ALT_SHA })

      assert_equal 2, status
      assert_equal 'blocked', rows[0]['verdict']
      assert_includes rows[0]['reason'], "fetched HEAD #{ALT_SHA} does not match pin #{SHA}"
    end
  end
end

# Verdict and exit-status regressions live in their own class to keep the
# matrix tests focused and the class size bounded.
class OraclesVerdictTest < OracleFixtureTest
  # A passing fixture must carry a real compat adapter, otherwise the runner's
  # placeholder probe would (correctly) refuse to call it completed.
  def build_completed(root, name, run: PASS_SCRIPT)
    dir = build_oracle(root, name, sha: local_pin(root, name), run: run)
    compat_dir = File.join(root, 'lib', 'compat')
    FileUtils.mkdir_p(compat_dir)
    File.write(File.join(compat_dir, "#{name}.rb"),
               "# frozen_string_literal: true\nrequire 'fast_rspec'\nFastRspec.install(name: '#{name}')\n")
    dir
  end

  def test_placeholder_checkouts_are_blocked_not_counted_as_completed
    Dir.mktmpdir do |root|
      build_placeholder(root, 'fake')
      status, rows, output = run_runner(root, env: { 'FAST_RSPEC_ROOT' => root })

      assert_placeholder_blocked(status, rows[0], output)
    end
  end

  def assert_placeholder_blocked(status, row, output)
    assert_equal 2, status
    assert_equal 'blocked', row['verdict']
    # The adapter exists but only requires fast_rspec: the probe must resolve
    # the real fixture, not a nonexistent file, to reach this reason.
    assert_equal 'compat adapter lib/compat/fake.rb is an inert placeholder, not a compatibility ' \
                 'implementation; upstream exit 0; upstream totals pass=3, fail=0, skip=0', row['reason']
    assert_equal({ 'verdict' => 'blocked', 'pass' => 3, 'pct' => nil }, row.slice('verdict', 'pass', 'pct'))
    assert_includes output, 'completed=0'
  end

  def test_all_skipped_runs_return_zero_with_no_completed_suite
    Dir.mktmpdir do |root|
      skip_txt = "# documented skips\ngamma:run suite unavailable (https://example.com/issue/1)\n"
      build_oracle(root, 'gamma', sha: local_pin(root, 'gamma'), run: CRASH_SCRIPT, skip_txt: skip_txt)
      status, rows, output = run_runner(root)

      assert_documented_skip(status, rows[0], output)
    end
  end

  def assert_documented_skip(status, row, output)
    assert_equal 0, status
    assert_equal 'skip', row['verdict']
    assert_includes row['reason'], 'suite unavailable'
    assert_equal({ 'verdict' => 'skip', 'pct' => nil }, row.slice('verdict', 'pct'))
    assert_includes output, 'completed=0'
    assert_includes output, 'skip=1'
  end

  def test_successful_completion_returns_zero_and_counts_completed
    Dir.mktmpdir do |root|
      build_completed(root, 'alpha')
      status, rows, output = run_runner(root)

      assert_completed_pass(status, rows[0], output)
    end
  end

  def assert_completed_pass(status, row, output)
    assert_equal 0, status
    assert_equal 'pass', row['verdict']
    assert_equal 0, row['upstream_exit']
    assert_includes output, 'completed=1'
    assert_includes output, 'suites →'
  end

  def test_non_zero_upstream_exit_with_accepted_totals_is_a_failure
    Dir.mktmpdir do |root|
      build_completed(root, 'alpha', run: FAILED_WITH_TOTALS_SCRIPT)
      status, rows, _output = run_runner(root)

      assert_failed_upstream_exit(status, rows[0])
    end
  end

  def assert_failed_upstream_exit(status, row)
    assert_equal 1, status
    assert_equal 'fail', row['verdict']
    assert_equal 2, row['upstream_exit']
    assert_equal 3, row['pass']
    assert_equal 0, row['fail']
    assert_includes row['reason'], 'exit 2'
  end

  # What the other suite proves says nothing about the floor of the one that crashed.
  def test_a_blocked_suite_fails_the_run_beside_one_that_completed
    Dir.mktmpdir do |root|
      build_completed(root, 'alpha')
      build_oracle(root, 'fake', sha: local_pin(root, 'fake'), run: CRASH_SCRIPT)
      status, rows, output = run_runner(root)

      assert_mixed_summary(status, rows.to_h { |row| [row['name'], row] }, output)
    end
  end

  def assert_mixed_summary(status, by_name, output)
    assert_equal 2, status
    assert_equal 'pass', by_name.fetch('alpha')['verdict']
    assert_equal 'blocked', by_name.fetch('fake')['verdict']
    assert_includes output, 'completed=1'
    assert_includes output, 'blocked=1'
    assert_includes output, 'completed for 1 suite(s), not for the 1 blocked'
  end
end

# The checkout decides the pin: what the runner fetched is only half of it.
class OracleFetchTest < OracleFixtureTest
  def test_checkout_of_another_commit_blocks
    Dir.mktmpdir do |root|
      build_oracle(root, 'minitest', sha: "#{SHA}\n", run: PASS_SCRIPT)

      status, rows, _output = run_runner(root, env: { 'GIT_REV' => SHA, 'GIT_CHECKOUT_REF' => ALT_SHA })

      assert_equal 2, status
      assert_equal 'blocked', rows[0]['verdict']
      assert_includes rows[0]['reason'], "fetched HEAD #{ALT_SHA} does not match pin #{SHA}"
    end
  end

  def test_tag_fallback_fetches_the_pin_when_the_sha_fetch_fails
    Dir.mktmpdir do |root|
      build_oracle(root, 'minitest', sha: "#{SHA}\ntag v5.27.0\n", run: PASS_SCRIPT)

      status, rows, _output = run_runner(root, env: { 'GIT_SHA_FETCH_FAILS' => '1', 'GIT_TAG_REV' => SHA })

      assert_equal 0, status
      assert_equal 'pass', rows[0]['verdict']
      assert_tag_fallback_fetches(root)
    end
  end

  def test_moved_tag_that_does_not_match_the_pin_blocks
    Dir.mktmpdir do |root|
      build_oracle(root, 'minitest', sha: "#{SHA}\ntag v5.27.0\n", run: PASS_SCRIPT)

      _status, rows, _output = run_runner(root, env: { 'GIT_SHA_FETCH_FAILS' => '1', 'GIT_TAG_REV' => ALT_SHA })

      assert_equal 'blocked', rows[0]['verdict']
      assert_includes rows[0]['reason'], "fetched HEAD #{ALT_SHA} does not match pin #{SHA}"
      assert_tag_fallback_fetches(root)
    end
  end

  def assert_tag_fallback_fetches(root)
    fetches = File.readlines(File.join(root, 'git.log'), chomp: true).grep(/scm .*fetch/)

    assert_equal 2, fetches.size
    assert_includes fetches[0], SHA
    assert_includes fetches[1], 'refs/tags/v5.27.0'
  end
end

class OracleLifecycleTest < OracleFixtureTest
  def test_bundle_install_failure_blocks
    Dir.mktmpdir do |root|
      build_oracle(root, 'faker', sha: local_pin(root, 'faker'), run: PASS_SCRIPT)

      status, rows, _output = run_runner(root, env: { 'STUB_EXIT' => '3' })

      assert_equal 2, status
      assert_equal 'blocked', rows[0]['verdict']
      assert_install_block(root, rows[0])
    end
  end

  def assert_install_block(root, row)
    assert_includes row['reason'], 'bundle install failed (exit 3)'
    overlay = File.join(root, 'test', 'oracles', 'faker', 'Gemfile')

    assert_includes File.read(File.join(root, 'bundle.log')), overlay
  end

  def test_the_install_step_does_not_inherit_the_parent_bundle_setup
    Dir.mktmpdir do |root|
      build_oracle(root, 'faker', sha: local_pin(root, 'faker'), run: PASS_SCRIPT)

      run_runner(root)
      log = File.read(File.join(root, 'bundle.log'))

      refute_includes log, 'RUBYOPT=-rbundler/setup'
      refute_includes log, 'BUNDLER_SETUP=/leaked/bundler/setup'
    end
  end

  def test_timeout_expires_the_suite_and_blocks
    Dir.mktmpdir do |root|
      build_oracle(root, 'vcr', sha: local_pin(root, 'vcr'), run: HANG_SCRIPT)

      status, rows, _output = run_runner(root, env: { 'ORACLE_TIMEOUT' => '1' })

      assert_equal 2, status
      assert_equal 'blocked', rows[0]['verdict']
      assert_includes rows[0]['reason'], 'timed out after 1s'
    end
  end

  def test_cached_checkout_is_reused_and_stale_pins_are_refetched
    Dir.mktmpdir do |root|
      build_oracle(root, 'minitest', sha: "#{SHA}\n", run: PASS_SCRIPT)
      run_runner(root, env: { 'GIT_REV' => SHA })
      run_runner(root, env: { 'GIT_REV' => SHA })

      assert_cache_reuse(root)
    end
  end

  def assert_cache_reuse(root)
    sha_path = File.join(root, 'test', 'oracles', 'minitest', '.sha')

    assert_equal 1, fetch_count(root)

    File.write(sha_path, "#{ALT_SHA}\n")
    run_runner(root, env: { 'GIT_REV' => ALT_SHA })

    assert_equal 2, fetch_count(root)
  end

  def test_local_pin_bypasses_version_control_entirely
    Dir.mktmpdir do |root|
      build_oracle(root, 'faker', sha: local_pin(root, 'faker'), run: PASS_SCRIPT)

      status, rows, _output = run_runner(root, env: { 'GIT_EXIT' => '127' })
      log = File.join(root, 'git.log')

      assert_equal 0, status
      assert_equal 'pass', rows[0]['verdict']
      refute_path_exists(log, 'local pins must not invoke the scm stub')
    end
  end

  def test_bundle_install_timeout_blocks
    Dir.mktmpdir do |root|
      build_oracle(root, 'faker', sha: local_pin(root, 'faker'), run: PASS_SCRIPT)

      status, rows, _output = run_runner(root, env: { 'ORACLE_TIMEOUT' => '1' }, bundle: HANG_SCRIPT)
      log = File.join(root, 'tmp', 'oracles', 'faker-install.log')

      assert_equal 2, status
      assert_equal 'blocked', rows[0]['verdict']
      assert_includes rows[0]['reason'], "bundle install timed out after 1s (#{log})"
    end
  end

  def test_local_pin_missing_directory_blocks_the_fetch
    Dir.mktmpdir do |root|
      build_oracle(root, 'faker', sha: "local #{File.join(root, 'src', 'ghost')}\n", run: PASS_SCRIPT)

      status, rows, _output = run_runner(root, env: { 'GIT_EXIT' => '127' })

      assert_equal 2, status
      assert_equal 'blocked', rows[0]['verdict']
      assert_broken_local_pin(rows[0], root)
    end
  end

  def assert_broken_local_pin(row, root)
    assert_includes row['reason'], "local pin #{row['pin']} is not a directory"
    refute_path_exists(File.join(root, 'git.log'), 'broken local pins must not invoke the scm stub')
  end
end

# On JRuby and TruffleRuby the same suites run beside CRuby's, with floors and files of their own.
class OracleEnginesTest < OracleFixtureTest
  def test_another_engine_is_held_to_its_own_floor
    floors = { '.floor' => 3, '.floor.jruby' => 2, '.floor.truffleruby' => 4 }

    assert_equal [0, 3, nil], outcome('ruby', floors)
    assert_equal [0, 2, 'above the floor of 2: raise test/oracles/alpha/.floor.jruby to 3'], outcome('jruby', floors)
    assert_equal [1, 4, 'regressed: 4 passed before'], outcome('truffleruby', floors)
  end

  def test_a_run_on_another_engine_says_that_it_has_no_floor
    assert_equal [0, nil, nil], outcome('ruby', {})
    assert_equal [0, nil, 'no floor for jruby'], outcome('jruby', { '.floor' => 4 })
    assert_equal [1, nil, '2 failure(s); no floor for jruby'], outcome('jruby', { '.floor' => 1 }, run: FAIL_SCRIPT)
  end

  def test_so_does_one_that_came_to_nothing
    status, _floor, reason = outcome('truffleruby', {}, run: CRASH_SCRIPT)

    assert_equal 2, status
    assert_equal 'no ORACLE RESULT after exit 1: upstream boom; no floor for truffleruby', reason
  end

  # A run on one engine must leave what the others wrote, and have a lockfile of its own.
  def test_engines_share_no_files
    script = "#{ENV_SCRIPT}\ncat \"$BUNDLE_GEMFILE\"\necho leak >> \"$ORACLE_LEAKS\"\n"
    Dir.mktmpdir do |root|
      build_oracle(root, 'alpha', sha: local_pin(root, 'alpha'), run: script)
      env = { 'RUN_ENV_LOG' => File.join(root, 'run-env.log') }
      %w[ruby jruby].each { |engine| run_runner(root, env: env, engine: engine) }

      assert_equal %w[alpha-install.log alpha.jruby-install.log alpha.jruby.gemfile alpha.jruby.leaks alpha.jruby.log
                      alpha.leaks alpha.log results.jruby.json results.json], Dir.children("#{root}/tmp/oracles").sort
      assert_includes File.read(env['RUN_ENV_LOG']), "BUNDLE_GEMFILE=#{root}/tmp/oracles/alpha.jruby.gemfile"
      assert_includes File.read("#{root}/tmp/oracles/alpha.jruby.log"),
                      %(eval_gemfile "#{root}/test/oracles/alpha/Gemfile")
    end
  end

  # The exit status, the floor and the reason of one suite on that engine.
  def outcome(engine, floors, run: PASS_SCRIPT)
    Dir.mktmpdir do |root|
      dir = build_oracle(root, 'alpha', sha: local_pin(root, 'alpha'), run: run)
      floors.each { |name, count| File.write(File.join(dir, name), "#{count}\n") }
      status, rows, = run_runner(root, engine: engine)
      [status, *rows[0].values_at('floor', 'reason')]
    end
  end
end

class OracleResultsTest < OracleFixtureTest
  def test_run_script_receives_contract_env_and_rubyopt_prefix
    Dir.mktmpdir do |root|
      env_log = File.join(root, 'run-env.log')
      build_oracle(root, 'minitest', sha: "#{SHA}\ntag v5.27.0\n", run: ENV_SCRIPT)

      _status, rows, _output = run_runner(root, env: { 'RUN_ENV_LOG' => env_log, 'GIT_REV' => SHA })

      assert_equal 'pass', rows[0]['verdict']
      lines = File.readlines(env_log, chomp: true).to_h { |line| line.split('=', 2) }

      assert_contract_env(lines, root)
    end
  end

  def assert_contract_env(lines, root)
    assert_equal Oracles::RUBYOPT_PREFIX, lines.fetch('RUBYOPT')
    assert_equal File.join(root, 'tmp', 'oracles', 'minitest'), lines.fetch('ORACLE_SRC')
    assert_equal 'minitest', lines.fetch('ORACLE_NAME')
    assert_equal File.expand_path(root), lines.fetch('FAST_RSPEC_ROOT')
    assert_equal File.join(root, 'test', 'oracles', 'minitest', 'Gemfile'), lines.fetch('BUNDLE_GEMFILE')
    assert_equal File.expand_path('../../tmp/bundle/oracle-minitest/lib', root), lines.fetch('BUNDLE_PATH')
    assert_equal '', lines.fetch('BUNDLER_SETUP')
  end

  def test_the_env_object_of_the_rake_task_does_not_leak_into_the_child
    Dir.mktmpdir do |root|
      env_log = File.join(root, 'run-env.log')
      build_oracle(root, 'minitest', sha: "#{SHA}\ntag v5.27.0\n", run: ENV_SCRIPT)

      _status, rows, _output = run_runner_with_env(root, 'RUN_ENV_LOG' => env_log, 'GIT_REV' => SHA)
      lines = File.readlines(env_log, chomp: true).to_h { |line| line.split('=', 2) }

      assert_equal 'pass', rows[0]['verdict']
      assert_contract_env(lines, root)
    end
  end

  def test_skip_txt_entries_merge_into_matching_rows_only
    Dir.mktmpdir do |root|
      build_oracle(root, 'alpha', sha: local_pin(root, 'alpha'), run: CRASH_SCRIPT, skip_txt: SKIP_TXT)
      build_oracle(root, 'beta', sha: local_pin(root, 'beta'), run: CRASH_SCRIPT)

      _status, rows, _output = run_runner(root)

      assert_skip_txt_merged(rows.to_h { |row| [row['name'], row] })
    end
  end

  def assert_skip_txt_merged(by_name)
    assert_equal 'skip', by_name.fetch('alpha')['verdict']
    assert_includes by_name.fetch('alpha')['reason'], 'frontends unimplemented'
    assert_includes by_name.fetch('alpha')['reason'], 'https://example.com/issue/42'
    assert_equal 'blocked', by_name.fetch('beta')['verdict']
    refute_includes(by_name.fetch('beta')['reason'], 'example.com')
  end

  def test_results_json_mirrors_the_docs_compat_columns
    Dir.mktmpdir do |root|
      build_oracle(root, 'alpha', sha: local_pin(root, 'alpha'), run: PASS_SCRIPT)
      compat_dir = File.join(root, 'lib', 'compat')
      FileUtils.mkdir_p(compat_dir)
      File.write(File.join(compat_dir, 'alpha.rb'), "# frozen_string_literal: true\nFastRspec.install(name: 'alpha')\n")

      status, rows, output = run_runner(root)

      assert_equal 0, status
      assert_row_shape(rows[0], root)
      assert_includes output, 'suites →'
    end
  end

  def assert_row_shape(row, root)
    assert_equal %w[name pin pass fail skip pct verdict reason upstream_exit floor gating], row.keys
    assert_equal expected_row(root), row
  end

  def expected_row(root)
    { 'name' => 'alpha', 'pin' => File.join(root, 'src', 'alpha'),
      'pass' => 3, 'fail' => 0, 'skip' => 0, 'pct' => 100, 'verdict' => 'pass',
      'reason' => nil, 'upstream_exit' => 0, 'floor' => nil, 'gating' => nil }
  end
end

class OracleKnownFailuresTest < Minitest::Test
  ORACLES = File.expand_path('../oracles', __dir__)
  LEDGER = File.expand_path('../../../../docs/idea/parity-divergences.md', __dir__)
  SIMPLECOV_0_EXAMPLES = 390

  # Its floor is as low as it is on purpose. It may not go lower for an example that nobody has explained.
  def test_every_example_that_the_floor_of_simplecov_0_leaves_out_is_in_the_ledger
    table = File.read(LEDGER)[/^## The \d+ failures of simplecov 0\.22's suite$.*?(?=^## )/m]
    rows = table.scan(/^\| (`.+?) \| (\d+) \|/).to_h { |examples, count| [examples, Integer(count)] }

    assert_equal(rows, rows.to_h { |examples, _count| [examples, examples.scan(/:\d+`|\[[\d:]+\]/).size] })
    assert_equal SIMPLECOV_0_EXAMPLES - Integer(File.read("#{ORACLES}/simplecov/.floor")), rows.values.sum
  end

  # The suite of simplecov 1 cannot load without some of upstream's private classes. Only those it lists get an empty
  # one: a private constant of ours stays private, and a name that nobody has stays unknown.
  def test_the_stand_ins_for_simplecov_1_hide_no_other_constant
    Dir.mktmpdir do |dir|
      File.write("#{dir}/helper.rb", "require 'simplecov/no_defaults'; require 'rspec/core'")
      code = <<~RUBY
        p SimpleCov::SourceFile::RubyDataParser.instance_methods(false)
        [-> { SimpleCov::Baseline::KEYS }, -> { SimpleCov::Unheard }].each do |look_up|
          look_up.call
        rescue NameError => e
          puts e.name
        end
      RUBY
      lib = File.expand_path('../../lib', __dir__)
      out, err, = Open3.capture3(RbConfig.ruby, "-I#{lib}/compat", "-I#{lib}", "-I#{dir}",
                                 '-r', "#{ORACLES}/simplecov-1/spec_setup", '-e', code)

      assert_equal "[]\nKEYS\nUnheard\n", out, err
    end
  end
end

class OracleRSpecWarningSetupTest < Minitest::Test
  def test_setup_enables_supported_warnings_when_strict_unused_block_is_unavailable
    assert_warning_setup('deprecated experimental')
  end

  def test_setup_keeps_strict_unused_block_when_the_runtime_supports_it
    assert_warning_setup('deprecated experimental strict_unused_block')
  end

  def test_setup_is_not_adapted_for_other_oracle_names
    %w[rspec-core rspec-expectations-extra rspec-mocks-extra].each do |oracle|
      _out, err, status = boot(oracle)

      assert_equal 1, status.exitstatus, oracle
      assert_includes err, 'unknown category: strict_unused_block'
    end
  end

  def test_unrelated_setter_errors_propagate
    _out, err, status = boot('rspec-expectations', 'TEST_WARNING_ERROR' => 'experimental')

    assert_equal 1, status.exitstatus
    assert_includes err, 'unexpected setter failure'
  end

  # Model the pinned helper and the runtime capability independently, without a fetch.
  WARNING_HELPER = <<~RUBY
    RSpec::Support.require_rspec_support 'ruby_features'

    module RSpec::Support
      module Spec
        module Warnings
          SUPPORTED_WARNINGS = %i[deprecated experimental strict_unused_block].freeze

          def self.setup
            SUPPORTED_WARNINGS.each { |flag| Warning[flag] = true }
          end
        end
      end
    end
  RUBY

  WARNING_RUNTIME = <<~'RUBY'
    categories = ENV.fetch('TEST_WARNING_CATEGORIES').split.map(&:to_sym) + [:performance]
    ENABLED_WARNINGS = {}
    Warning.define_singleton_method(:categories) { categories }
    Warning.define_singleton_method(:[]=) do |category, value|
      raise ArgumentError, "unknown category: #{category}" unless categories.include?(category)
      raise ArgumentError, 'unexpected setter failure' if category.to_s == ENV['TEST_WARNING_ERROR']

      ENABLED_WARNINGS[category] = value
    end
    WARNING_SETTER = Warning.method(:[]=)
  RUBY

  WARNING_BOOT = <<~RUBY
    require 'rspec/support'
    RSpec::Support.require_rspec_support 'spec/warnings'
    RSpec::Support::Spec::Warnings.setup
    abort 'Warning setter changed' unless WARNING_SETTER == Warning.method(:[]=)
    abort 'Warning list unfrozen' unless RSpec::Support::Spec::Warnings::SUPPORTED_WARNINGS.frozen?
    puts ENABLED_WARNINGS.select { |_, value| value }.keys.join(' ')
    begin
      Warning[:not_a_warning_category] = true
    rescue ArgumentError => e
      puts e.message
    end
  RUBY
  private_constant :WARNING_HELPER, :WARNING_RUNTIME, :WARNING_BOOT

  private

  def assert_warning_setup(categories)
    %w[rspec-expectations rspec-mocks].each do |oracle|
      out, err, status = boot(oracle, 'TEST_WARNING_CATEGORIES' => categories)

      assert_predicate status, :success?, err
      assert_equal '', err
      assert_equal "#{categories}\nunknown category: not_a_warning_category\n", out
    end
  end

  def boot(oracle, overrides = {})
    Dir.mktmpdir do |src|
      lib = File.join(src, 'rspec-support/lib')
      runtime = File.join(src, 'warning_runtime.rb')
      leaks = File.join(src, 'leaks')
      write_warning_fixture(lib, runtime)
      result = Open3.capture3(warning_env(src, lib, runtime, leaks, oracle).merge(overrides),
                              RbConfig.ruby, '-e', WARNING_BOOT)

      refute_path_exists leaks, 'the bootstrap loaded an upstream library file'
      result
    end
  end

  def warning_env(src, lib, runtime, leaks, oracle)
    {
      'RUBYOPT' => "-r#{runtime} #{Oracles::RUBYOPT_PREFIX}", 'RUBYLIB' => lib,
      'ORACLE_SRC' => src, 'ORACLE_NAME' => oracle, 'ORACLE_LEAKS' => leaks,
      'TEST_WARNING_CATEGORIES' => 'deprecated experimental', 'TEST_WARNING_ERROR' => nil
    }
  end

  def write_warning_fixture(lib, runtime)
    helper = File.join(lib, 'rspec/support/spec/warnings.rb')
    FileUtils.mkdir_p(File.dirname(helper))
    File.write(helper, WARNING_HELPER)
    File.write(File.join(lib, 'rspec/support.rb'), "abort 'upstream rspec/support was loaded'\n")
    File.write(runtime, WARNING_RUNTIME)
  end
end

# The oracle run scripts parse the upstream suite's totals line through
# test/oracles/support/totals.rb: the unit suite pins that parsing so a wrong
# regex cannot ship unnoticed and turn a failing suite into a skip.
class OraclesTotalsTest < Minitest::Test
  def test_rspec_totals_line_counts
    result = totals('12 examples, 0 failures')

    assert_equal 12, result.passed
    assert_equal 0, result.failed
    assert_equal 0, result.skipped
  end

  def test_rspec_failures_and_pending_are_not_passes
    result = totals('5 examples, 1 failure, 2 pending')

    assert_equal 2, result.passed
    assert_equal 1, result.failed
    assert_equal 2, result.skipped
  end

  def test_errors_outside_of_examples_count_as_failures
    result = totals('2 examples, 0 failures, 1 error occurred outside of examples')

    assert_equal 1, result.passed
    assert_equal 1, result.failed
    assert_equal 0, result.skipped
  end

  def test_the_last_totals_line_wins
    result = totals("12 examples, 0 failures\n3 examples, 1 failure")

    assert_equal 2, result.passed
    assert_equal 1, result.failed
  end

  def test_minitest_totals_line_counts
    result = Oracles::Totals.parse('12 runs, 24 assertions, 2 failures, 1 errors, 3 skips', dialects: [:runs])

    assert_equal 6, result.passed
    assert_equal 3, result.failed
    assert_equal 3, result.skipped
  end

  def test_test_unit_and_minitest_summaries_are_summed
    text = "42 tests, 100 assertions, 0 failures, 0 errors, 0 skips\n" \
           '0 runs, 0 assertions, 0 failures, 0 errors, 0 skips'
    result = Oracles::Totals.parse(text, dialects: %i[runs tests], policy: :sum)

    assert_equal 42, result.passed
    assert_equal 0, result.failed
    assert_equal 0, result.skipped
  end

  def test_the_first_dialect_with_a_totals_line_wins
    text = "5 examples, 0 failures\n7 runs, 1 assertions, 0 failures, 0 errors, 0 skips"
    result = Oracles::Totals.parse(text, dialects: %i[runs rspec])

    assert_equal 7, result.passed
  end

  private

  def totals(text) = Oracles::Totals.parse(text)
end

# The shell wrappers are the contract between a suite and the runner's
# upstream_exit. Exercise the checked-in scripts with a stubbed bundle and
# totals helper so a wrapper that swallows a suite failure, or returns 0 when
# no totals line was parsed, fails here.
class OracleLauncherExitTest < OracleFixtureTest
  LAUNCHERS = %w[database_cleaner factory_bot faker minitest rspec-core rspec-expectations rspec-mocks
                 rspec-rails simplecov vcr webmock].freeze

  # Compare a name-keyed map so a failure identifies the offending launcher.
  def launcher_statuses(root, suite_exit:, totals_exit:)
    LAUNCHERS.to_h do |name|
      [name, launcher_status(root, name, suite_exit: suite_exit, totals_exit: totals_exit)]
    end
  end

  def test_suite_failure_is_preserved_when_totals_parse
    Dir.mktmpdir do |root|
      statuses = launcher_statuses(root, suite_exit: 2, totals_exit: 0)

      assert_equal LAUNCHERS.to_h { |name| [name, 2] }, statuses
    end
  end

  def test_totals_parse_failure_is_not_reported_as_success
    Dir.mktmpdir do |root|
      statuses = launcher_statuses(root, suite_exit: 0, totals_exit: 1)

      assert_equal LAUNCHERS.to_h { |name| [name, 1] }, statuses
    end
  end

  def test_a_clean_suite_and_totals_parse_return_zero
    Dir.mktmpdir do |root|
      statuses = launcher_statuses(root, suite_exit: 0, totals_exit: 0)

      assert_equal LAUNCHERS.to_h { |name| [name, 0] }, statuses
    end
  end

  private

  def launcher_status(root, name, suite_exit:, totals_exit:)
    bin = launcher_bin(root, suite_exit, totals_exit)
    src = File.join(root, 'src', name)
    # faker's launcher copies two of these out of the checkout, webmock's corrects the server.
    FileUtils.mkdir_p([src, *%w[src/test src/tasks src/spec/support].map { |dir| File.join(root, dir) }])
    File.write(File.join(root, 'src/spec/support/webmock_server.rb'), "socket.read(1)\nsocket.puts <<EOT\nEOT\n")
    launcher = File.join(real_root, 'oracles', name, 'run')
    Dir.chdir(src) do
      _out, _err, status = Open3.capture3(launcher_env(root, bin, name), 'bash', launcher)
      status.exitstatus
    end
  end

  def launcher_bin(root, suite_exit, totals_exit)
    bin = File.join(root, 'bin')
    FileUtils.mkdir_p(bin)
    write_stub(bin, 'bundle', "#!/bin/sh\nexit #{suite_exit}\n")
    write_stub(bin, 'ruby', "#!/bin/sh\nexit #{totals_exit}\n")
    bin
  end

  def real_root = File.expand_path('..', __dir__)

  def launcher_env(root, bin, name)
    {
      'PATH' => "#{bin}:/usr/bin:/bin",
      'FAST_RSPEC_ROOT' => real_root,
      'ORACLE_SRC' => File.join(root, 'src'),
      'ORACLE_NAME' => name
    }.merge(bundle_env(root, bin))
  end

  def bundle_env(root, _bin)
    {
      'BUNDLE_GEMFILE' => File.join(root, 'Gemfile'),
      'BUNDLE_PATH' => File.join(root, 'bundle'),
      'BUNDLER_SETUP' => File.join(root, 'bundler', 'setup'),
      'STUB_LOG' => File.join(root, 'bundle.log'),
      'RUBYOPT' => ''
    }
  end
end

class OraclesTotalsCLITest < Minitest::Test
  def test_the_command_line_prints_the_result_line
    Dir.mktmpdir do |root|
      out = StringIO.new
      err = StringIO.new

      status = cli(root, '12 examples, 0 failures', out: out, err: err)

      assert_equal 0, status
      assert_equal "ORACLE RESULT pass=12 fail=0 skip=0\n", out.string
      assert_equal '', err.string
    end
  end

  def test_the_command_line_reports_a_missing_totals_line
    Dir.mktmpdir do |root|
      out = StringIO.new
      err = StringIO.new

      status = cli(root, 'upstream boom', out: out, err: err)

      assert_equal 1, status
      assert_equal '', out.string
      assert_includes err.string, 'no totals line'
    end
  end

  def test_the_command_line_reports_a_suite_that_ran_nothing
    Dir.mktmpdir do |root|
      out = StringIO.new
      err = StringIO.new

      status = cli(root, '0 examples, 0 failures', out: out, err: err)

      assert_equal 1, status
      assert_equal '', out.string
      assert_includes err.string, 'nothing executed'
    end
  end

  def test_the_command_line_rejects_an_unknown_dialect
    error = begin
      Oracles::Totals::CLI.run(['--dialect', 'nope'], out: StringIO.new, err: StringIO.new)
      nil
    rescue ArgumentError => e
      e
    end

    assert error, 'an unknown totals dialect must be rejected'
    assert_includes error.message, 'unknown totals dialect'
  end

  private

  def cli(root, output, out:, err:)
    file = File.join(root, 'suite.log')
    File.write(file, "#{output}\n")
    Oracles::Totals::CLI.run(['--dialect', 'rspec', '--oracle', 'minitest', file], out: out, err: err)
  end
end
