# frozen_string_literal: true

require 'test_helper'
require 'tmpdir'
require 'fast_rspec/doctor'

# What a Gemfile looks like after an edit of `fast_rspec doctor --fix`.
class DoctorGemEditorTest < Minitest::Test
  GROUPS = %i[development test].freeze

  def test_a_line_goes_and_everything_else_stays_as_it_is
    text = "source 'https://rubygems.org'\r\ngem 'rspec'\r\ngem  \"rake\" ,'~> 13' # für alle"

    assert_equal text.sub("gem 'rspec'\r\n", ''), without(text, 'rspec')
    assert_equal text, without(text, 'vcr')
    assert_equal text[/.*rspec'/m], without(text, 'rake')
  end

  def test_a_call_across_several_lines_goes_as_a_whole
    assert_equal "gem 'a'\ngem 'b'\n", without(<<~GEMFILE, 'faker')
      gem 'a'
      gem 'faker', # the data
          '~> 3.0',

          require: %w[
            faker
          ] # and more
      gem 'b'
    GEMFILE
  end

  def test_several_on_one_line
    text = "gem 'a'; gem 'vcr', '6'; gem('webmock') # HTTP\n"

    { %w[vcr] => "gem 'a'; gem('webmock') # HTTP\n", %w[webmock] => "gem 'a'; gem 'vcr', '6' # HTTP\n",
      %w[vcr webmock] => "gem 'a' # HTTP\n", %w[a vcr webmock] => '' }.each do |gems, left|
      assert_equal left, without(text, *gems)
    end
  end

  def test_a_block_goes_with_its_last_line_and_so_does_the_one_around_it
    text = "gem 'a'\n\n# For tests\ngroup :test do\n  platforms :mri do\n    gem 'vcr'\n  end\nend\n\ngem 'b'\n"

    assert_equal "gem 'a'\n\ngem 'b'\n", without(text, 'vcr')
    assert_equal "gem 'a'\n", without("gem 'a'\ngroup(:test) { gem 'vcr'; gem 'webmock' }\n", 'webmock', 'vcr')
  end

  def test_a_block_with_a_comment_in_it_or_that_was_empty_before_stays
    text = "group :test do\n  # gem 'a'\n  gem 'vcr'\nend\ngroup :ci do\nend\n"

    assert_equal "group :test do\n  # gem 'a'\nend\ngroup :ci do\nend\n", without(text, 'vcr')
  end

  # It is about the lines below it, up to the next gap.
  def test_a_comment_goes_with_the_last_line_that_it_is_about
    magic = "# frozen_string_literal: true\n"
    browser = "# Browser\ngem 'capybara'\n"
    text = "#{magic}# Factories\n# and data\ngem 'factory_bot'\ngem 'faker'\n#{browser}"

    assert_equal text.sub("gem 'factory_bot'\n", ''), without(text, 'factory_bot')
    assert_equal magic + browser, without(text, 'factory_bot', 'faker')
  end

  # `bundle gem` ends a gemspec with it, which is where people add their lines.
  def test_the_text_that_bundler_puts_into_each_gemspec_stays
    guide = "  # For more information, check out our\n  # guide at: https://bundler.io/guides/creating_gem.html\n"
    text = "Gem::Specification.new do |spec|\n#{guide}  spec.add_development_dependency 'rspec'\nend\n"
    after = edited(text, 'add_development_dependency') { |editor| editor.remove('rspec') }

    assert_equal text.sub(/^.*'rspec'\n/, ''), after
  end

  def test_no_gap_is_left_behind
    text = "group :test do\n  gem 'vcr'\n\n  gem 'a'\n\n  gem 'webmock'\n\n  gem 'b'\n\n  gem 'faker'\nend\n"

    assert_equal "group :test do\n  gem 'a'\n\n  gem 'b'\nend\n", without(text, 'vcr', 'webmock', 'faker')
    assert_equal "gem 'a'\n", without("gem 'a'\n\ngem 'vcr'\n", 'vcr')
    assert_equal "gem 'a'", without("gem 'a'\n\ngem 'vcr'", 'vcr')
  end

  def test_require_false_goes_to_the_end_of_the_call_in_its_style
    { "gem 'minitest', '~> 5' # old\n" => "gem 'minitest', '~> 5', require: false # old\n",
      "gem('minitest')\n" => "gem('minitest', require: false)\n",
      "gem 'minitest',\n    :group => :test\n" => "gem 'minitest',\n    :group => :test, :require => false\n" }
      .each { |before, after| assert_equal(after, edited(before) { |editor| editor.unrequire('minitest') }) }
  end

  def test_a_new_line_takes_the_place_of_the_old_one
    text = "gem \"rake\"\n\ngroup :test, :development do\n  # Tests\n  gem \"rspec-rails\"\n  gem \"debug\"\nend\n"

    assert_equal text.sub("Tests\n", "Tests\n  gem \"fast_rspec\", \"~> 1.0\"\n"), with_ours(text)
  end

  def test_a_comment_about_the_old_line_alone_does_not_become_one_about_the_new_line
    text = "gem 'a'\n\n# The framework\ngem 'rspec-rails'\n\ngem 'b'\n"

    assert_equal text.sub('# The', "gem 'fast_rspec', '~> 1.0'\n\n# The"), with_ours(text, groups: %i[default])
  end

  def test_lines_in_alphabetical_order_stay_so
    text = "group :development, :test do\n  gem 'debug'\n  gem 'faker'\n  gem 'rspec-rails'\nend\n"

    assert_equal text.sub("'faker'\n", "'faker'\n  gem 'fast_rspec', '~> 1.0'\n"), with_ours(text)
    assert_equal "gem 'a'\ngem 'b'\ngem 'fast_rspec', '~> 1.0'\n", with_ours("gem 'a'\ngem 'b'\n", groups: %i[default])
  end

  # Every line has a comment of its own there, as in a new Rails app.
  def test_a_new_line_below_one_with_a_comment_is_set_apart
    text = "group :development, :test do\n  # Debugging\n  gem 'debug'\nend\n"

    assert_equal text.sub("'debug'\n", "'debug'\n\n  gem 'fast_rspec', '~> 1.0'\n"), with_ours(text)
  end

  # In a block for some platforms or from another source it would be something else.
  def test_a_group_is_made_if_there_is_none_for_just_these
    text = "group :test do\n  gem 'a'\nend\nplatforms :mri do\n  group :development, :test do\n    gem 'b'\n  end\nend"
    added = "\n\ngroup :development, :test do\n  gem 'fast_rspec', '~> 1.0'\nend"

    assert_equal text + added, with_ours(text)
    assert_equal "gem 'a'#{added}\n", with_ours("gem 'a'\n\n")
    assert_equal "group :development, :test do\n  gem 'fast_rspec', '~> 1.0'\nend\n",
                 with_ours("group :development, :test do\nend\n")
  end

  def test_a_line_of_a_gemspec_looks_like_its_neighbours
    text = "Gem::Specification.new do |s|\n  s.name = 'a'\n  s.add_development_dependency(\"rspec\", \"~> 3\")\nend\n"
    after = edited(text, 'add_development_dependency') do |editor|
      editor.add('fast_rspec', version: '~> 1.0', near: %w[rspec])
      editor.remove('rspec')
    end

    assert_equal text.sub('"rspec", "~> 3"', '"fast_rspec", "~> 1.0"'), after
  end

  private

  def without(text, *gems) = edited(text) { |editor| gems.each { |gem| editor.remove(gem) } }

  def with_ours(text, groups: GROUPS)
    edited(text) { |editor| editor.add('fast_rspec', version: '~> 1.0', groups: groups, near: %w[rspec-rails]) }
  end

  def edited(text, call = 'gem')
    Dir.mktmpdir do |root|
      File.binwrite("#{root}/Gemfile", text)
      source = FastRspec::Doctor::Source.new(FastRspec::Doctor::Project.new(root), 'Gemfile')
      yield FastRspec::Doctor::GemEditor.new(source, call)
      source.text.dup.force_encoding(text.encoding)
    end
  end
end
