# frozen_string_literal: true

require 'fileutils'
require 'fast_rspec/batteries/simplecov/namespace'

module SimpleCov
  module Formatter
    class << self
      # `SimpleCov.formatter` holds a class or something that already is a formatter.
      def instance_for(formatter) = formatter.is_a?(Class) ? formatter.new : formatter

      def format(formatter, result) = instance_for(formatter).format(result)

      # Tells a process that ends later that there is a report, whatever the formatter wrote.
      def stamp_path = File.join(::SimpleCov.coverage_path, '.report_stamp')

      def stamp
        FileUtils.mkdir_p(::SimpleCov.coverage_path)
        FileUtils.touch(stamp_path)
      end
    end
  end
end
