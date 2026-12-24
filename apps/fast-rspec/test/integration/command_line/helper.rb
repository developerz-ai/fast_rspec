# frozen_string_literal: true

require 'fileutils'
require 'pty'
require 'rbconfig'
require 'shellwords'
require 'timeout'
require 'tmpdir'

# Runs a command in the same small project three times at once: on upstream, on fast_rspec serially
# and on fast_rspec in parallel. What it prints, its exit status and the files it leaves must match.
module CommandLineHelper
  ROOT = File.expand_path('../../..', __dir__)
  # Not the bundle's own bin directory: other bundles, with fast_rspec in them, write to it, too.
  UPSTREAM = %w[rspec-core minitest rake].map { |name| Gem.loaded_specs.fetch(name).bin_dir }.freeze
  PATH = [*UPSTREAM, ENV.fetch('PATH')].join(':').freeze
  OURS = { 'RUBYLIB' => "#{ROOT}/lib/compat:#{ROOT}/lib", 'PATH' => "#{ROOT}/exe:#{PATH}" }.freeze
  STACKS = {
    upstream: { 'PATH' => PATH },
    serial: { **OURS, 'FAST_RSPEC_WORKERS' => '1' },
    parallel: { **OURS, 'FAST_RSPEC_WORKERS' => '3' }
  }.freeze
  # Nothing of the machine or of the run that these tests are part of, whose workers set the first.
  CLEAN = {
    'FAST_RSPEC_WORKERS' => nil, **ENV.keys.grep(/\AFAST_RSPEC_/).to_h { |name| [name, nil] },
    'BUNDLE_BIN_PATH' => nil, 'CI' => nil, 'NO_COLOR' => nil, 'RUBYLIB' => nil, 'RUBYOPT' => '-rbundler/setup',
    'SEED' => nil, 'SPEC_OPTS' => nil, 'TERM' => 'xterm', 'TESTOPTS' => nil, 'TEST_ENV_NUMBER' => nil,
    'XDG_CACHE_HOME' => nil, 'XDG_CONFIG_HOME' => nil
  }.freeze

  LIBRARIES = Regexp.union(ROOT, Gem.dir, *RbConfig::CONFIG.values_at('rubylibdir', 'sitedir'))
  TIME = /\d+(?:\.\d+)?(?:e-\d+)?/
  # What differs between any two runs of upstream, too.
  VARIABLE = {
    /(?:\d+ minutes? )?#{TIME} seconds?/ => 'T seconds',
    /T seconds average/ => 'T seconds',
    /#{TIME}% of total time/ => 'P% of total time',
    /"(run_time|duration|load_time|slowest|total|total_time|average)":#{TIME}/ => '"\1":T',
    /"start":"[^"]+"/ => '"start":T',
    /(?<=['"]duration['"]>)#{TIME}s/ => 'Ts',
    /\| T seconds +\|/ => '| T |',
    /Finished in #{TIME}s, .*/ => 'Finished in Ts',
    /= #{TIME} s = / => '= T s = ',
    /\h{8}-\h{4}-\h{4}-\h{4}-\h{12}/ => 'UUID',
    /0x\h{8,}/ => '0xX',
    /#(<|&lt;)([\w:]+):\d+/ => '#\1\2:N',
    /\(oid=\d+\)/ => '(oid=N)',
    /#{LIBRARIES}\S*(?: ('|&#39;).*?\1)?/ => 'LIB',
    /^(?:[ \t]*(?:\e\[\d+m)?(?:from |# )?LIB(?:\e\[0m)?\n)+/ => "LIB\n",
    /"LIB"(?:,"LIB")*/ => '"LIB"',
    '},{"id"' => "},\n{\"id\"", # for a readable difference
    /(?<=DEFAULT_FAILURE_NOTIFIER = ).*/ => 'SOURCE' # a failure without a line in the spec shows the library's
  }.freeze
  # What a parallel run may say besides.
  PARALLEL = {
    # What fails in parallel runs twice, and so do -d and Minitest's `must_equal` say something twice.
    /^((?:Exception '|DEPRECATED: ).*\n)\1/ => '\1',
    # Below the summary, and only about failures that have not come back alone. RSpec's has an empty line there itself.
    /(?<= skips\n| details\.\n)\n(?=\d+ more groups? or class(?:es)? failed|The command repeats what)/ => '',
    /^(?:\d+ more groups? or class(?:es)? failed|The command repeats what the worker) .*\n(?:Reproduce: .*\n)?/ => ''
  }.freeze
  GIVEN_SEED = /seed[ =]+\d|rand(?:om)?:\d|(?:\A|\s)-s ?\d/i

  SPEC_SUITE = {
    'spec/spec_helper.rb' => '',
    **Dir.glob('**/*_spec.rb', base: "#{__dir__}/specs/suite")
         .to_h { |name| ["spec/#{name}", File.read("#{__dir__}/specs/suite/#{name}")] }
  }.freeze

  # `terminal` connects $stdout to one. `first` runs ahead of the command that counts.
  def assert_same_as_upstream(command, files, env: {}, terminal: false, first: nil)
    outcomes = STACKS.map do |stack, stack_env|
      Thread.new do
        in_project(files) do |project|
          run_in(project, first, { **CLEAN, **stack_env, **env }) if first
          [stack, outcome(project, command, { **CLEAN, **stack_env, **env }, terminal)]
        end
      end
    end.to_h(&:value)
    outcomes.each { |stack, outcome| outcome.transform_values! { |text| normalise(text, stack) } }
    hide_seeds(outcomes) unless seed_given?(command, files, env)
    upstream = outcomes.delete(:upstream)

    outcomes.each { |stack, ours| assert_same_outcome(upstream, ours, stack, command) }
  end

  # Shows the output as it is, line by line.
  def mu_pp_for_diff(text) = text

  # For a frontend that reports in another order in parallel.
  def comparable(text, _stack) = text

  private

  def assert_same_outcome(upstream, ours, stack, command)
    (upstream.keys | ours.keys).each do |part|
      expected, actual = [upstream, ours].map { |outcome| comparable(outcome.fetch(part, '(none)'), stack) }

      assert_equal expected, actual, "#{part} of `#{command}`, #{stack}"
    end
  end

  def in_project(files)
    Dir.mktmpdir do |dir|
      dir = File.realpath(dir)
      FileUtils.mkdir_p("#{dir}/project")
      files.each do |name, content|
        path = File.expand_path(name.sub('~', '..'), "#{dir}/project")
        FileUtils.mkdir_p(File.dirname(path))
        File.binwrite(path, content)
      end
      yield "#{dir}/project"
    end
  end

  # All files that are there in the end: what was written, by the run ahead too, and what is gone.
  def outcome(project, command, env, terminal)
    out, err, status = run_in(project, command, env, terminal: terminal)
    { 'exit status' => status.to_s, 'stdout' => out, 'stderr' => err, **files_in(project) }
      .transform_values { |text| text.gsub(File.dirname(project).b, '') }
  end

  def run_in(project, command, env, terminal: false)
    readers, writers = [terminal ? PTY.open : IO.pipe, IO.pipe].transpose
    pid = Process.spawn({ **env, 'HOME' => File.dirname(project) }, *command.shellsplit,
                        chdir: project, in: File::NULL, out: writers[0], err: writers[1], pgroup: true)
    writers.each(&:close)
    texts = readers.map { |reader| Thread.new { drain(reader) } }
    status = status_of(pid, command)
    [*texts.map(&:value), status.exitstatus || "signal #{status.termsig}"]
  end

  # Once it has ended, which it does with us if we are told to stop.
  def status_of(pid, command)
    status = Timeout.timeout(120) { Process.wait2(pid).last }
  rescue Timeout::Error
    raise "#{command} did not end"
  ensure
    Process.kill(:KILL, -pid) unless status
  end

  def drain(reader)
    text = +''.b
    loop { text << reader.readpartial(65_536) }
  rescue EOFError
    text
  rescue Errno::EIO # how a terminal ends
    text.gsub("\r\n", "\n") # which it makes of every line end
  ensure
    reader.close
  end

  def files_in(project)
    Dir.glob('**/*', File::FNM_DOTMATCH, base: project).sort.filter_map do |name|
      path = "#{project}/#{name}"
      [name, File.binread(path)] if File.file?(path) && !name.start_with?('.fast_rspec/', 'tmp/fast_rspec')
    end.to_h
  end

  def normalise(text, stack)
    text = text.dup.force_encoding(Encoding::UTF_8).scrub { |bytes| "<#{bytes.unpack1('H*')}>" }
    VARIABLE.each { |pattern, replacement| text.gsub!(pattern, replacement) }
    PARALLEL.each { |pattern, replacement| text.gsub!(pattern, replacement) } if stack == :parallel
    text
  end

  # A seed that nobody chose is another one in each run; one that somebody did must be reported.
  def seed_given?(command, files, env)
    [command, *env.map { |variable| variable.join('=') }, *files.values].any? { |text| text.b.match?(GIVEN_SEED) }
  end

  def hide_seeds(outcomes)
    outcomes.each_value { |outcome| outcome.each_value { |text| text.gsub!(/seed[ =]\d+/, 'seed N') } }
  end
end
