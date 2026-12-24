# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'tmpdir'
require 'fast_rspec/doctor'

# How `fast_rspec doctor --fix` writes to a file of the project.
class DoctorSourceTest < Minitest::Test
  Kept = FastRspec::Doctor::Source::Kept
  GIT = { 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1' }.freeze

  # A magic comment counts only above the first line of code, and a shebang only in the first line of all.
  def test_the_first_line_of_code_comes_below_what_has_to_stay_first
    { "#!/usr/bin/env ruby\n# encoding: utf-8\n%srequire 'a'\n" => "\n", "%s\nA = 1" => "\n", '%s' => "\n",
      "\xEF\xBB\xBF# frozen_string_literal: true\r\n\r\n%sa\r\n" => "\r\n\r\n",
      "%s# Setup\nA = 1\n" => "\n\n" }.each do |text, line_end|
      after = changed(format(text, '')) { |source| source.require_first(%w[fast_rspec]) }

      assert_equal format(text, "require 'fast_rspec'#{line_end}").b, after
    end
  end

  def test_a_line_that_came_too_late_moves_up
    text = "require \"a\"\nrequire \"fast_rspec\" # ours\nbegin\n  require \"fast_rspec\"\nend\n"

    assert_equal "require \"fast_rspec\"\nrequire \"a\"\nbegin\n  require \"fast_rspec\"\nend\n",
                 changed(text) { |source| source.require_first(%w[fast_rspec]) }
  end

  def test_the_mode_of_the_file_stays
    in_project("#!/usr/bin/env ruby\na\n") do |source, path|
      File.chmod(0o751, path)
      source.substitute(/^a$/, 'b')
      source.save

      assert_equal ["#!/usr/bin/env ruby\nb\n", 0o100751], [File.read(path), File.stat(path).mode]
      assert_equal %w[a.rb], Dir.children(File.dirname(path))
    end
  end

  def test_nothing_is_written_that_ruby_cannot_parse
    in_project("a\n") do |source, path|
      source.substitute(/a/, 'a(')

      assert_match(/cannot parse/, assert_raises(Kept) { source.save }.message)
      assert_equal "a\n", File.read(path)
    end
  end

  # Another project may use it too.
  def test_a_link_out_of_the_project_is_not_followed
    Dir.mktmpdir do |root|
      Dir.mkdir("#{root}/app")
      File.write("#{root}/shared.rb", "a\n")
      File.symlink("#{root}/shared.rb", "#{root}/app/a.rb")

      assert_match(/link to/, assert_raises(Kept) { source_in("#{root}/app") }.message)
    end
  end

  # Those of the user are in no commit yet, so git could not bring them back.
  def test_only_lines_that_git_has_may_go
    in_project("a\r\nb\r\n") do |_, path|
      root = File.dirname(path)
      [%w[init -q], %w[add .], %w[-c user.name=a -c user.email=a commit -qm a]].each { |command| git(root, *command) }
      File.binwrite(path, "a\r\nb\r\nc\r\n")

      assert_equal "b\r\nc\r\nd", saved(root, /a\r\n(.*)\r\n/m, "\\1\r\nd")
      assert_match(/commit it first: c\z/, assert_raises(Kept) { saved(root, /c/, '') }.message)
    end
  end

  def test_a_file_that_git_does_not_know_only_gets_longer
    in_project("a\n") do |_, path|
      root = File.dirname(path)
      git(root, 'init', '-q')

      assert_equal "a\nb\n", saved(root, /\z/, "b\n")
      assert_match(/commit it first: a\z/, assert_raises(Kept) { saved(root, /a/, 'c') }.message)
    end
  end

  private

  def in_project(text)
    Dir.mktmpdir do |root|
      File.binwrite("#{root}/a.rb", text)
      yield source_in(root), "#{root}/a.rb"
    end
  end

  def source_in(root) = FastRspec::Doctor::Source.new(FastRspec::Doctor::Project.new(root), 'a.rb')

  def changed(text)
    in_project(text) do |source, path|
      yield source
      source.save
      File.binread(path)
    end
  end

  def saved(root, pattern, with)
    source_in(root).tap { |source| source.substitute(pattern, with) }.save
    File.binread("#{root}/a.rb")
  end

  def git(root, *)
    out, status = Open3.capture2e(GIT, 'git', '-C', root, *)

    assert_predicate status, :success?, out
  end
end
