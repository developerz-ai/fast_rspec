# frozen_string_literal: true

require 'test_helper'
require 'fileutils'
require 'tmpdir'
require_relative '../rspec_core/support/command'

class UserCacheTest < Minitest::Test
  include RSpecCore::Command

  SPEC = "2.times { |i| RSpec.describe(i.to_s) { it('a') { sleep 0.05 } } }"

  # A home directory, and a project without a tmp/. Neither is where this suite says temporary files are.
  def in_project(spec = SPEC)
    with_specs('a_spec.rb' => spec) do |root|
      Dir.mktmpdir { |home| yield File.realpath(root), home }
    end
  end

  def run_suite(root, **variables)
    rspec(root, 'a_spec.rb',
          env: { 'FAST_RSPEC_WORKERS' => '2', 'XDG_CACHE_HOME' => nil, 'TMPDIR' => __dir__, **variables })
  end

  def test_a_project_without_a_tmp_directory_has_its_log_there
    in_project do |root, home|
      run_suite(root, 'HOME' => home)
      logs = Dir.glob("#{home}/**/fast_rspec/*", File::FNM_DOTMATCH).select { |path| File.file?(path) }

      assert_equal(["#{root.gsub('/', '%2F')}.log"], logs.map { |path| File.basename(path) })
      assert_equal 2, File.foreach(logs.first).grep(%r{\t\./a_spec\.rb\t}).size
      assert_equal %w[a_spec.rb], Dir.children(root)
    end
  end

  def test_the_directory_for_caches_that_the_user_has_chosen
    in_project do |root, home|
      run_suite(root, 'HOME' => home, 'XDG_CACHE_HOME' => "#{home}/a/b")

      assert_equal 1, Dir.children("#{home}/a/b/fast_rspec").size
      run_suite(root, 'HOME' => home, 'XDG_CACHE_HOME' => 'relative')

      assert_equal %w[a_spec.rb], Dir.children(root)
    end
  end

  def test_no_place_for_it_is_not_worth_a_word
    in_project do |root, home|
      File.write("#{home}/file", '')
      [{ 'HOME' => nil }, { 'HOME' => '' }, { 'HOME' => "#{home}/gone" }, { 'XDG_CACHE_HOME' => "#{home}/file" }]
        .each do |variables|
          result = run_suite(root, 'HOME' => home, **variables)

          assert_equal [0, []], [result.status, result.err.lines.grep(/log|cache/)]
        end

      assert_equal [%w[file], %w[a_spec.rb]], [Dir.children(home), Dir.children(root)]
    end
  end

  def test_projects_that_are_gone_are_forgotten
    in_project do |root, home|
      kept = ["#{home}/100% x:y", home].each { |path| FileUtils.mkdir_p(path) }
      directory = "#{home}/fast_rspec"
      Dir.mkdir(directory)
      logs = [*kept, "#{home}/gone"].map { |path| File.basename(log_of(path, home)) }
      FileUtils.touch(logs.map { |name| File.join(directory, name) })
      run_suite(root, 'HOME' => nil, 'XDG_CACHE_HOME' => home)

      assert_equal [*logs.first(2), File.basename(log_of(root, home))].sort, Dir.children(directory).sort
    end
  end

  # As generators and the tests of gem templates make them, each in a directory with a new name.
  def test_nothing_is_kept_of_a_temporary_project
    in_project do |root, home|
      run_suite(root, 'HOME' => home, 'TMPDIR' => File.dirname(root))

      assert_empty Dir.children(home)
    end
  end

  # On a machine that has run the whole suite before, unlike the others.
  def test_a_part_of_a_divided_suite_does_not_go_by_it
    in_project do |root, home|
      run_suite(root, 'HOME' => home)

      assert_includes run_suite(root, 'HOME' => home, 'FAST_RSPEC_PARTITION' => '1/2').err, 'no timings'
    end
  end

  private

  def log_of(root, caches)
    code = 'puts FastRspec::Runner::UserCache.new(ARGV[0]).path'
    lib = File.expand_path('../../../lib', __dir__)
    ruby = [RbConfig.ruby, "-I#{lib}", '-rfast_rspec', '-e', code, root]
    IO.popen({ 'XDG_CACHE_HOME' => caches, 'TMPDIR' => __dir__ }, ruby, &:read).chomp
  end
end
