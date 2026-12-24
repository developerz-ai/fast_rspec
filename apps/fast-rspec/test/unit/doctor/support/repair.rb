# frozen_string_literal: true

require 'bundler'
require 'fileutils'
require 'open3'
require 'stringio'
require 'tmpdir'

# What `fast_rspec doctor --fix` makes of a project with these files, in a bundle made up for it.
module DoctorRepair
  HEAD = "source 'https://rubygems.org'\n\n"
  # Any later version that does not break anything: '~> 1.0' of 1.0.2.
  WANTED = "~> #{FastRspec::VERSION[/\A\d+\.\d+/]}".freeze
  OURS = "  gem 'fast_rspec', '#{WANTED}'\n".freeze
  OUR_GROUP = "group :development, :test do\n#{OURS}end\n".freeze
  RAILS = "#{HEAD}gem 'rails'\n\ngroup :development, :test do\n  gem 'rspec-rails'\n  gem 'faker'\nend\n\n" \
          "group :test do\n  gem 'webmock'\nend\n".freeze
  GIT = { 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1' }.freeze

  private

  # Returns the exit code, what was said and the files.
  def fix(files, **)
    Dir.mktmpdir do |root|
      write(root, files)
      status, report = fix_in(root, **)
      [status, report, files.to_h { |name, _| [name, File.read("#{root}/#{name}")] }]
    end
  end

  # The lines of the group for tests in the Gemfile after it.
  def test_group(lines, files = {}, **)
    gemfile = fix({ 'Gemfile' => "#{HEAD}group :test do\n#{lines}end\n", **files }, **).last['Gemfile']
    gemfile[/^group :test do\n(.*)^end/m, 1]
  end

  def write(root, files)
    files.each do |name, content|
      FileUtils.mkdir_p(File.dirname("#{root}/#{name}"))
      File.write("#{root}/#{name}", content)
    end
  end

  # The names of the gems and their groups are read from the files, as Bundler does.
  def fix_in(root, versions: {}, needs: {}, load_path: [], shared: false)
    lines = Bundler::Dsl.evaluate("#{root}/Gemfile", Pathname("#{root}/Gemfile.lock"), {}).dependencies
    named = lines.map(&:name)
    bundle = FastRspec::Doctor::Bundle.new(
      named: named, unrequired: lines.select { |line| line.autorequire == [] }.map(&:name), elsewhere: {},
      groups: lines.to_h { |line| [line.name, line.groups] }, load_path: load_path, versions: versions, shared: shared,
      needs: [*named, *needs.values.flatten].to_h { |gem| [gem, needs.fetch(gem, [])] }
    )
    out = StringIO.new
    [FastRspec::Doctor::Fix.new(root: root, bundle: bundle, starts_over: true, out: out).run, out.string]
  end

  def git(root, *)
    out, status = Open3.capture2e(GIT, 'git', '-C', root, *)

    assert_predicate status, :success?, out
  end

  def commit(root)
    git(root, 'init', '-q')
    git(root, 'add', '.')
    git(root, '-c', 'user.name=a', '-c', 'user.email=a', 'commit', '-qm', 'a')
  end
end
