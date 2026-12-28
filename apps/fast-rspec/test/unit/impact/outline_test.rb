# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'fast_rspec/impact'

if FastRspec::Impact::Outline.available?
  class ImpactOutlineTest < Minitest::Test
    Outline = FastRspec::Impact::Outline

    MODEL = <<~RUBY
      # frozen_string_literal: true

      # What people write.
      class Post < ApplicationRecord
        LIMIT = 3 # so far
        SQL = <<~SQL.freeze
          select 1
        SQL
        scope :recent, -> { order(:created_at) }

        def title(short = false)
          short ? super[0, LIMIT] : super
        end

        private def secret = 1

        class << self
          def newest = recent.first
        end
      end
    RUBY

    SPEC = <<~'RUBY'
      require 'rails_helper'

      RSpec.describe Post, type: :model do
        let(:post) { build(:post) }

        def helper = 1

        %w[a b].each do |title|
          it("takes #{title}") { expect(post).to be_valid }
        end

        describe('#title') { it { is_expected.to be_nil } }
      end
    RUBY

    TEST = <<~RUBY
      require_relative '../test_helper'

      class PostTest < ActiveSupport::TestCase
        parallelize_me!
        setup { @post = posts(:one) }

        test 'title' do
          assert @post.title
        end

        def test_body = assert(@post.body)
      end
    RUBY

    def test_what_runs_only_when_called_is_not_in_it
      { 'short ? super[0, LIMIT] : super' => "raise 'x'\n\n\n    # why\n    1", 'order(:created_at)' => 'all',
        'private def secret = 1' => 'private def secret = 2', 'recent.first' => 'recent.last',
        '# What people write.' => "# Something else,\n# in two lines.", ' # so far' => '' }.each do |before, after|
        assert_equal outline(MODEL), outline(edited(MODEL, before, after)), after
      end
    end

    def test_everything_else_is
      { 'LIMIT = 3' => 'LIMIT = 4', 'select 1' => 'select 2', ':recent' => ':latest', 'short = false' => 'short = true',
        'def title' => 'def name', 'ApplicationRecord' => 'Record', 'class << self' => 'class << Post',
        'frozen_string_literal: true' => 'frozen_string_literal: false', 'class Post' => "include X\nclass Post",
        "end\nend\n" => "end\nend\n__END__\ndata" }.each do |before, after|
        refute_equal outline(MODEL), outline(edited(MODEL, before, after)), after
      end
    end

    # Not blocks: those in the body of a class run early in any case, and are in the outline.
    def test_where_what_is_left_out_begins
      lines = MODEL.lines.each_with_index.filter_map { |text, index| index + 1 if text.match?(/def |->/) }

      assert_equal lines, Outline.new(MODEL, 'a.rb').omitted.sort
      assert_empty Outline.new(TEST, 'a_test.rb', tests: true).omitted
      assert_nil Outline.new("#{MODEL}\ndef", 'a.rb').omitted
    end

    def test_tests_do_nothing_for_others
      [SPEC, TEST].each { |source| assert_equal outline(''), outline(source, tests: true), source }
    end

    def test_what_a_test_file_does_for_others
      [
        "FAKE = 1\n#{SPEC}", edited(SPEC, 'def helper = 1', "class Fake\nend"),
        edited(SPEC, 'def helper = 1', 'macro :x'), "RSpec.configure { |config| config.order = :random }\n#{SPEC}",
        "RSpec.shared_examples('x') { it { } }\n#{SPEC}",
        edited(TEST, 'parallelize_me!', 'LIMIT = 1'), "class Minitest::Test\n  include X\nend\n#{TEST}",
        "module Helper\nend\n#{TEST}", "ENV['A'] = '1'\n#{TEST}",
        edited(SPEC, '%w[a b].each do |title|', "%w[a b].each do |title|\nObject.const_set(title, 1)")
      ].each { |source| refute_equal outline(''), outline(source, tests: true), source }
    end

    def test_requires_are_told_by_the_path_they_lead_to
      assert_equal %w[rails_helper], Outline.new(SPEC, 'spec/models/a_spec.rb', tests: true).requires
      assert_equal %w[/test/test_helper], Outline.new(TEST, 'test/models/a_test.rb', tests: true).requires
    end

    # As on Ruby 4.1, where Prism is a part of Ruby and no gem that every bundle has. In a process of its own, as it
    # takes a constant away.
    def test_goes_by_the_prism_that_is_a_part_of_ruby
      skip 'no other Ruby has --changed' unless RUBY_ENGINE == 'ruby'
      script = <<~RUBY
        require 'prism'
        Object.const_set(:Ruby, Module.new) unless defined?(Ruby)
        Ruby.const_set(:Prism, Object.__send__(:remove_const, :Prism)) unless defined?(Ruby::Prism)
        $LOADED_FEATURES.reject! { |file| file.end_with?('/prism.rb') }
        $LOAD_PATH.reject! { |directory| File.file?(File.join(directory, 'prism.rb')) }
        require 'fast_rspec/base'
        require 'fast_rspec/impact'
        outline = FastRspec::Impact::Outline.new("def a\n  1\nend\n", 'a.rb')
        print FastRspec::Impact::Outline.available?, outline.omitted
      RUBY
      output, = Open3.capture2e(RbConfig.ruby, "-I#{File.expand_path('../../../lib', __dir__)}", '-e', script)

      assert_equal 'true[1]', output
    end

    private

    def outline(source, **) = Outline.new(source, 'app/post.rb', **).digest

    def edited(source, before, after)
      assert_includes source, before
      source.sub(before) { after }
    end
  end
end
