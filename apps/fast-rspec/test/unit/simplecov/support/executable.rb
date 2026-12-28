# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'tmpdir'
require_relative '../../support/ruby_command'

# Runs exe/simplecov in the directory of a project.
module CoverageExecutable
  EXECUTABLE = File.expand_path('../../../../exe/simplecov', __dir__)
  ENVIRONMENT = { 'HOME' => '/nonexistent', 'NO_COLOR' => nil, 'FORCE_COLOR' => nil, 'RUBYOPT' => nil,
                  'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1' }.freeze

  def in_directory(files = {})
    Dir.mktmpdir do |dir|
      dir = File.realpath(dir)
      write(dir, files)
      yield dir
    end
  end

  def write(dir, files)
    files.each do |path, content|
      FileUtils.mkdir_p(File.dirname("#{dir}/#{path}"))
      File.binwrite("#{dir}/#{path}", content)
    end
  end

  # [stdout, stderr, exit code]
  def simplecov_in(dir, *, env: {})
    out, err, status = RubyCommand.capture({ **ENVIRONMENT, **env }, EXECUTABLE, *, chdir: dir)
    [out.force_encoding('UTF-8'), err.force_encoding('UTF-8'), status.exitstatus]
  end

  def git(dir, *)
    identity = %w[-c user.name=a -c user.email=a@example.com -c commit.gpgsign=false]
    out, status = Open3.capture2e(ENVIRONMENT.slice('GIT_CONFIG_GLOBAL', 'GIT_CONFIG_NOSYSTEM'), 'git', *identity, *,
                                  chdir: dir)
    raise out unless status.success?
  end
end
