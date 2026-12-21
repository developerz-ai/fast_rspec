# frozen_string_literal: true

require_relative '../minitest'

# Every test is declared thread-safe, and proves something.
Minitest::Test.parallelize_me!

begin
  require 'minitest/proveit'
rescue LoadError
  warn 'NOTE: `gem install minitest-proveit` for even more hellish tests'
end
