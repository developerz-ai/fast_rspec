# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# Coverage is global to a process, so these tests run small projects in processes of their own.
module CoverageProject
  LIB = File.expand_path('../../../../lib', __dir__)

  Run = Struct.new(:out, :err, :status, :dir) do
    def resultset = JSON.parse(File.read(File.join(dir, 'coverage/.resultset.json')))
    def last_run = JSON.parse(File.read(File.join(dir, 'coverage/.last_run.json')))
    def json = JSON.parse(File.read(File.join(dir, 'coverage/coverage.json')))
    def report = File.read(File.join(dir, 'coverage/index.html'))
  end

  CALCULATOR = <<~RUBY
    class Calculator
      def sign(number)
        if number.negative?
          -1
        else
          1
        end
      end

      def never
        :called
      end
    end
  RUBY

  # Yields a runner of scripts in a new project made of `files`, and the project's directory.
  def in_project(files = {})
    Dir.mktmpdir do |dir|
      dir = File.realpath(dir)
      { 'lib/calculator.rb' => CALCULATOR, **files }.each do |path, content|
        FileUtils.mkdir_p(File.dirname(File.join(dir, path)))
        File.write(File.join(dir, path), content)
      end
      yield ->(script, env = {}) { run_script(dir, script, env) }, dir
    end
  end

  def run_script(dir, script, env)
    env = { 'HOME' => '/nonexistent', 'COVERAGE' => nil, 'RUBYOPT' => nil, 'PARALLEL_TEST_GROUPS' => nil,
            'TEST_ENV_NUMBER' => nil, 'NO_COLOR' => '1' }.merge(env)
    command = [RbConfig.ruby, '-W', "-I#{LIB}/compat", "-I#{LIB}", '-Ilib', '-e', script]
    out, err, status = Open3.capture3(env, *command, chdir: dir)
    Run.new(out, err, status, dir)
  end
end
