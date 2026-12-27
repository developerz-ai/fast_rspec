# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'tmpdir'
require_relative '../rspec_core/support/command'

class UserCacheTest < Minitest::Test
  include RSpecCore::Command

  Runner = FastRspec::Runner

  # A home directory with a project in it.
  def in_home
    Dir.mktmpdir do |home|
      home = File.realpath(home)
      Dir.mkdir("#{home}/project")
      yield "#{home}/project", home
    end
  end

  # Where temporary files are matters, or all that these tests make would count as temporary.
  def cache(root, **variables) = Runner::UserCache.new(root, { 'TMPDIR' => __dir__, **variables })

  # As a run does. Returns the names of all logs that are there then.
  def save(root, **variables)
    FileUtils.touch("#{root}/a_spec.rb")
    cache = cache(root, **variables)
    log = Runner::RuntimeLog.new(cache.path, root: root, cache: cache)
    log.record(Runner::Group.new('a_spec.rb', '1'), Runner::RuntimeLog::Entry.new(1.0, 1, false, {}))
    log.save
    cache.path ? Dir.children(File.dirname(cache.path)) : []
  end

  def test_a_project_without_a_tmp_directory_has_its_log_there
    in_home do |root, home|
      File.write("#{root}/a_spec.rb", "RSpec.describe('a') { it('b') {} }")
      env = { 'HOME' => home, 'XDG_CACHE_HOME' => nil, 'TMPDIR' => __dir__, 'FAST_RSPEC_WORKERS' => '2' }
      rspec(root, 'a_spec.rb', env: env)
      logs = Dir.glob("#{home}/**/fast_rspec/*", File::FNM_DOTMATCH).select { |path| File.file?(path) }

      assert_equal(["#{root.gsub('/', '%2F')}.log"], logs.map { |path| File.basename(path) })
      assert_includes File.read(logs.first), "\t./a_spec.rb\t1\n"
      assert_equal %w[a_spec.rb], Dir.children(root)
    end
  end

  def test_the_directory_for_caches_that_the_user_has_chosen
    in_home do |root, home|
      assert_equal 1, save(root, 'HOME' => home, 'XDG_CACHE_HOME' => "#{home}/a/b").size
      assert_path_exists "#{home}/a/b/fast_rspec"
      refute_includes cache(root, 'HOME' => home, 'XDG_CACHE_HOME' => 'relative').path, 'relative'
    end
  end

  def test_there_may_be_no_place_for_it
    in_home do |root, home|
      File.write("#{home}/file", '')
      nowhere = [{}, { 'HOME' => '' }, { 'HOME' => "#{home}/gone" }, { 'XDG_CACHE_HOME' => "#{home}/file" }]

      assert_equal [nil], nowhere.map { |variables| cache(root, **variables).path }.uniq
      assert_nil cache("/#{'x' * 250}", 'HOME' => home).path
    end
  end

  # On Windows a drive may be gone, and nothing is above it.
  def test_a_place_on_a_drive_that_is_not_there
    code = <<~RUBY
      def File.exist?(_path) = false
      def File.directory?(_path) = false
      p FastRspec::Runner::UserCache.new('/project', { 'XDG_CACHE_HOME' => '/cache' }).path
    RUBY
    code = "Timeout.timeout(20) { #{code} }"
    out, = Open3.capture2e(RbConfig.ruby, "-I#{ROOT}/lib", '-rtimeout', '-rfast_rspec/base', '-e', code)

    assert_equal "nil\n", out
  end

  # As generators and the tests of gem templates make them, each in a directory with a new name.
  def test_nothing_is_kept_of_a_temporary_project
    in_home do |root, home|
      assert_nil cache(root, 'HOME' => home, 'TMPDIR' => home).path
      assert_nil Runner::UserCache.new('/tmp/project', { 'HOME' => home }).path if File.realpath('/tmp') == '/tmp'
    end
  end

  def test_projects_that_are_gone_are_forgotten
    in_home do |root, home|
      others = ["#{home}/100% x:y", "#{home}/gone"].each { |path| FileUtils.mkdir_p(path) }
      others.each do |path|
        save(path, 'HOME' => home)
        log = cache(path, 'HOME' => home).path.delete_suffix('.log')
        FileUtils.touch(["#{log}.changed-rspec", "#{log}.changed-minitest", "#{log}.failed-rspec"])
      end
      FileUtils.rm_r(others.last)

      left = save(root, 'HOME' => home)

      assert_equal 5, left.size
      assert(left.none? { |name| name.include?('gone') })
    end
  end

  # On a machine that has run the whole suite before, unlike the others.
  def test_a_part_of_a_divided_suite_does_not_go_by_it
    in_home { |root, _home| refute_predicate Runner::RuntimeLog.shared(root), :kept? }
  end
end
