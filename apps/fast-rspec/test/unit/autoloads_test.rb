# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'tmpdir'

# What threads need loaded before they start.
class AutoloadsTest < Minitest::Test
  parallelize_me!

  LIB = File.expand_path('../../lib', __dir__)

  def test_settles_our_lazy_constants
    assert_equal "nil\n", ruby(<<~RUBY)
      require 'rspec/core'
      FastRspec::Autoloads.settle!
      p RSpec::Core::Formatters.autoload?(:ExceptionPresenter)
    RUBY
  end

  # Where one thread autoloads a constant that another defines, having required its file, both can
  # wait for ever. Every worker here meets the same matchers for the first time.
  def test_the_thread_pool_settles_them_first
    Dir.mktmpdir do |dir|
      File.write("#{dir}/a_spec.rb", <<~RUBY)
        LAZY = RSpec::Matchers::BuiltIn.constants.select { |name| RSpec::Matchers::BuiltIn.autoload?(name) }
        2.times { |i| RSpec.describe(i.to_s) { it('a') { sleep 0.01; print RSpec::Matchers::BuiltIn.autoload?(LAZY.last).inspect } } }
      RUBY
      out, err, = Open3.capture3({ 'FAST_RSPEC_POOL' => 'thread', 'FAST_RSPEC_WORKERS' => '2' }, RbConfig.ruby,
                                 '-I', "#{LIB}/compat", '-I', LIB, "#{LIB}/../exe/rspec", 'a_spec.rb', chdir: dir)

      assert_equal 'nil.nil.', out.lines.first&.chomp, err
    end
  end

  def test_leaves_what_no_worker_thread_will_ask_for
    assert_equal ":Isolation\n", ruby(<<~RUBY)
      FastRspec::Autoloads.settle!
      p(%i[Isolation Runner].find { |name| FastRspec.autoload?(name) })
    RUBY
  end

  def test_settles_the_standard_library_that_minitest_leaves
    assert_equal "[]\n", ruby(<<~RUBY)
      require 'minitest'
      FastRspec::Autoloads.settle!
      p %i[Delegator Etc FileUtils OptionParser StringIO Tempfile].select { |name| Object.autoload?(name) }
    RUBY
  end

  def test_leaves_files_that_would_load_a_gem_ruby_does_not_ship
    assert_equal "[false, true, true]\n", ruby(<<~RUBY)
      p %w[mocha json fast_rspec/rspec/core].map { |feature| FastRspec::Autoloads.send(:shipped?, feature) }
    RUBY
  end

  def test_loads_only_our_files_and_rubys_own
    assert_equal "[]\n", ruby(<<~RUBY)
      require 'rspec/core'
      require 'minitest'
      require 'vcr'
      require 'webmock'
      before = $LOADED_FEATURES.dup
      FastRspec::Autoloads.settle!
      # Gems Ruby ships, in whichever version the bundle holds: a gem directory or, on
      # TruffleRuby, one next to the standard library.
      shipped = lambda do |file|
        name = file[%r{/gems/([^/]+?)-\\d[^/]*/lib/}, 1] || file[%r{/lib/([^/]+)/lib/}, 1]
        name && FastRspec::Autoloads.send(:shipped?, name)
      end
      # TruffleRuby keeps its own versions of some files beside the others.
      rubys = [*RbConfig::CONFIG.values_at('rubylibdir', 'rubyarchdir'), "\#{RbConfig::CONFIG['prefix']}/lib/truffle/"]
      p(($LOADED_FEATURES - before).reject { |file| file.start_with?(FastRspec::LIB, *rubys) || shipped.call(file) })
    RUBY
  end

  LEFT_FOR_LATER = {
    'a.rb' => '', 'thing.rb' => <<~'RUBY', 'thing/part.rb' => <<~'PART', 'thing/deep.rb' => <<~DEEP
      class Thing
        autoload :Part, "#{__dir__}/thing/part"
        Old = 1; deprecate_constant :Old
        def self.constants = raise
      end
    RUBY
      require 'set'
      class Thing::Part; autoload :Deep, "#{__dir__}/deep"; end
    PART
      require_relative '../a'
      Thing::Part::Deep = 1
    DEEP
  }.freeze

  def test_settles_what_the_project_leaves_for_later
    skip 'only done on TruffleRuby; JRuby warns of deprecated constants whatever is set' if RUBY_ENGINE == 'jruby'

    in_project(LEFT_FOR_LATER) do |dir|
      assert_equal "[nil, nil]\n", ruby(<<~RUBY, chdir: dir)
        $stderr = $stdout
        Warning[:deprecated] = true
        require './thing'
        FastRspec::Autoloads.settle_project
        p [Thing.autoload?(:Part), Thing::Part.autoload?(:Deep)]
      RUBY
    end
  end

  # An optional part: a file that requires a gem, or another file that does. And one that fails is no harm.
  def test_leaves_what_the_project_may_never_use
    in_project('thing.rb' => <<~RUBY, 'a.rb' => <<~A, 'b.rb' => <<~B, 'c.rb' => <<~C) do |dir|
      module Thing; { A: 'a', B: 'b', C: 'c' }.each { |name, file| autoload name, "\#{__dir__}/\#{file}" }; end
    RUBY
      $begun = 'a'
      require("mocha")
    A
      $begun = 'b'
      require_relative 'a'
    B
      $begun = 'c'
      exit
    C
      assert_equal "\"c\"\n", ruby(<<~RUBY, chdir: dir)
        require './thing'
        FastRspec::Autoloads.settle_project
        p $begun
      RUBY
    end
  end

  def test_leaves_what_is_not_the_projects
    in_project('thing.rb' => 'module Thing; autoload :Part, "\#{__dir__}/part"; end', 'part.rb' => '') do |dir|
      assert_equal "false\n", ruby(<<~RUBY, chdir: Dir.tmpdir)
        require '#{dir}/thing'
        FastRspec::Autoloads.settle_project('#{dir}/lib')
        p Thing.autoload?(:Part).nil?
      RUBY
    end
  end

  # TruffleRuby shows a thread the module that another thread is still loading.
  def test_no_worker_thread_meets_half_a_module
    skip 'other Rubies let a thread wait' unless RUBY_ENGINE == 'truffleruby'

    in_project('thing.rb' => <<~RUBY, 'part.rb' => <<~PART) do |dir|
      module Thing; autoload :Part, "\#{__dir__}/part"; end
      4.times { |i| RSpec.describe(i.to_s) { it('a') { Thing::Part.decode } } }
    RUBY
      module Thing::Part
        sleep 0.5
        def self.decode = nil
      end
    PART
      out, = Open3.capture2e({ 'FAST_RSPEC_CONFIRM' => '0', 'FAST_RSPEC_WORKERS' => '4' }, RbConfig.ruby,
                             '-I', "#{LIB}/compat", '-I', LIB, "#{LIB}/../exe/rspec", './thing.rb', chdir: dir)

      assert_includes out, '4 examples, 0 failures'
    end
  end

  private

  def in_project(files)
    Dir.mktmpdir do |dir|
      dir = File.realpath(dir)
      files.each do |name, code|
        FileUtils.mkdir_p(File.dirname("#{dir}/#{name}"))
        File.write("#{dir}/#{name}", code)
      end
      yield dir
    end
  end

  def ruby(code, **)
    options = ['-I', "#{LIB}/compat", '-I', LIB, '-rfast_rspec/base', '-e', code]
    out, err, status = Open3.capture3(RbConfig.ruby, *options, **)

    assert_predicate status, :success?, err
    out
  end
end
