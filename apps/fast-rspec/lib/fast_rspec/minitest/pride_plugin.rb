# frozen_string_literal: true

require_relative '../minitest'

module Minitest
  def self.plugin_pride_options(opts, _options)
    opts.on('-p', '--pride', 'Pride. Show your testing pride!') { PrideIO.pride! }
  end

  def self.plugin_pride_init(options)
    return unless PrideIO.pride?

    colors = ENV['TERM'].to_s.match?(/^xterm|-(?:256color|direct)$/) ? PrideLOL : PrideIO
    io = colors.new(options[:io])
    reporter.reporters.grep(Reporter).each { |reporter| reporter.io = io if reporter.io.tty? }
  end

  # An IO that colours the dots. Everything else goes to the real one.
  class PrideIO
    ESC = "\e["
    NND = "#{ESC}0m".freeze
    ALARM = "#{ESC}41m#{ESC}37m".freeze

    class << self
      def pride! = @pride = true

      def pride? = @pride || false
    end

    attr_reader :io

    def initialize(io)
      @io = io
      @colors ||= (31..36).to_a
      @size = @colors.size
      @index = 0
    end

    def print(text)
      case text
      when '.', 'S' then io.print pride(text)
      when 'E', 'F' then io.print "#{ALARM}#{text}#{NND}"
      else io.print text
      end
    end

    def puts(*lines)
      lines = lines.map { |line| line.to_s.sub('Finished') { fabulous } }
      io.puts(*lines)
    end

    def pride(char) = "#{ESC}#{next_color}m#{char == '.' ? '*' : char}#{NND}"

    def respond_to_missing?(name, include_all = false) = io.respond_to?(name, include_all) || super

    def method_missing(name, ...) = io.public_send(name, ...)

    private

    def next_color
      @colors[@index % @size].tap { @index += 1 }
    end

    def fabulous
      @index = 0
      'Fabulous run'.each_char.map { |char| pride(char) }.join
    end
  end

  # The same in 256 colours: a sine wave per channel, a third of a turn apart.
  class PrideLOL < PrideIO
    PI_3 = Math::PI / 3
    SHADES = 6

    def initialize(io)
      wave = ->(step, phase) { ((3 * Math.sin((step / 3.0) + phase)) + 3).to_i }
      @colors = Array.new(SHADES * 7) do |step|
        red, green, blue = [0, 4 * PI_3, 2 * PI_3].map { |phase| wave[step, phase] }
        (36 * red) + (6 * green) + blue + 16
      end.rotate(4) # starts at red
      super
    end

    def pride(char) = "#{ESC}38;5;#{next_color}m#{char}#{NND}"
  end
end
