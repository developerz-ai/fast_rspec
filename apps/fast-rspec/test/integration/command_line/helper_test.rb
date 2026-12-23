# frozen_string_literal: true

require_relative 'helper'

# A comparison that cannot fail proves nothing. Here ours does something else on purpose, in every
# way that counts.
class CommandLineHelperTest < Minitest::Test
  include CommandLineHelper

  FILES = { 'kept' => 'before' }.freeze

  def test_what_may_differ_does_not_matter
    script = <<~'RUBY'
      puts "Run options: --seed #{rand(9999)}", "Finished in #{rand}s, 1 runs/s"
      warn Dir.pwd
      File.write('new', 'x')
      File.delete('kept')
      exit 3
    RUBY

    assert_same_as_upstream('ruby a.rb', { **FILES, 'a.rb' => script })
  end

  {
    'exit status' => 'exit 3',
    'stdout' => "puts 'Reproduce: it'",
    'stderr' => "warn 'x'",
    'new' => "File.write('new', '')",
    'kept' => "File.delete('kept')"
  }.each do |part, script|
    define_method("test_a_difference_is_noticed_in #{part}") do
      assert_noticed(part, 'ruby a.rb', { **FILES, 'a.rb' => only_ours(script) })
    end
  end

  # The run that counts leaves the file alone, on both sides.
  def test_what_the_run_ahead_left_is_noticed
    files = { **FILES, 'a.rb' => only_ours("File.write('kept', 'after')") }

    assert_noticed('kept', 'ruby -e 1', files, first: 'ruby a.rb')
  end

  {
    'the environment' => ['ruby a.rb', {}, { 'SEED' => '7' }],
    'an argument' => ['ruby a.rb SEED=7', {}, {}],
    'a short option' => ['ruby a.rb -s 7', {}, {}],
    'an order' => ['ruby a.rb --order rand:7', {}, {}],
    'a file' => ['ruby a.rb', { '.rspec' => '--seed 7' }, {}]
  }.each do |place, (command, files, env)|
    define_method("test_the_wrong_seed_is_noticed_if_the_right_one_is_in #{place}") do
      script = "puts 'Run options: --seed ' + (ENV['FAST_RSPEC_WORKERS'] ? '8' : '7')"

      assert_noticed('stdout', command, { **files, 'a.rb' => script }, env: env)
    end
  end

  private

  def only_ours(script) = "if ENV['FAST_RSPEC_WORKERS']\n  #{script}\nend\n"

  def assert_noticed(part, command, files, **)
    difference = assert_raises(Minitest::Assertion) { assert_same_as_upstream(command, files, **) }

    assert_includes difference.message, "#{part} of `#{command}`, serial"
  end
end
