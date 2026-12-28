# frozen_string_literal: true

require 'test_helper'
require_relative '../support/executable'

class SimpleCovCleanAndOpenTest < Minitest::Test
  parallelize_me!
  include CoverageExecutable

  FILES = %w[coverage/index.html coverage/.resultset.json coverage/assets/a.js a.rb].to_h { |path| [path, ''] }.freeze

  def test_the_reports_are_removed
    in_directory(FILES) do |dir|
      assert_equal ["simplecov clean: would remove coverage (4 entries)\n", '', 0],
                   simplecov_in(dir, 'clean', '--dry-run')
      assert_equal ["simplecov clean: removed coverage\n", '', 0], simplecov_in(dir, 'clean')
      assert_equal %w[a.rb], Dir.children(dir)
    end
  end

  def test_nothing_to_remove
    in_directory do |dir|
      assert_equal ["simplecov clean: coverage doesn't exist; nothing to do\n", '', 0], simplecov_in(dir, 'clean')
      assert_equal ['', '', 0], simplecov_in(dir, 'clean', '--quiet')
    end
  end

  # As with `coverage_dir '.'`.
  def test_the_project_is_not_removed_with_them
    in_directory('sub/project/lib/a.rb' => '') do |dir|
      project = "#{dir}/sub/project"
      { '.' => project, '..' => project, project => "#{project}/lib" }.each do |setting, place|
        write(project, '.simplecov' => "SimpleCov.coverage_dir #{setting.inspect}")

        assert_equal ['', "simplecov clean: refusing to remove unsafe coverage directory #{setting.inspect}\n", 1],
                     simplecov_in(place, 'clean', '-q')
        assert_path_exists "#{project}/lib/a.rb"
      end
    end
  end

  # It may have named another directory, and what is removed is gone.
  def test_nothing_is_removed_if_the_settings_fail
    in_directory(**FILES, '.simplecov' => "SimpleCov.coverage_dir 'reports'\nraise 'oh'") do |dir|
      out, err, status = simplecov_in(dir, 'clean')

      assert_equal ['', 1], [out, status]
      assert_equal "simplecov clean: removes nothing, as #{dir}/.simplecov may name another directory\n", err.lines.last
      assert_path_exists "#{dir}/coverage/index.html"
    end
  end

  def test_open_starts_the_program_of_the_system
    skip 'It starts another program there' unless RbConfig::CONFIG['host_os'].match?(/linux|bsd/)

    in_directory(**FILES, 'bin/xdg-open' => "#!/bin/sh\necho \"$1\" > opened\nexit $STATUS") do |dir|
      File.chmod(0o755, "#{dir}/bin/xdg-open")
      path = { 'PATH' => "#{dir}/bin:#{ENV.fetch('PATH')}" }

      assert_equal ['', '', 0], simplecov_in(dir, 'open', env: { **path, 'STATUS' => '0' })
      assert_equal "coverage/index.html\n", File.read("#{dir}/opened")
      assert_equal ['', '', 1], simplecov_in(dir, 'open', '--report', 'a.rb', env: { **path, 'STATUS' => '3' })
    end
  end

  def test_no_report_to_open
    in_directory do |dir|
      assert_equal ['', "simplecov open: coverage/index.html not found\n", 1], simplecov_in(dir, 'open')
    end
  end
end
