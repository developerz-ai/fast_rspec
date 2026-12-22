# frozen_string_literal: true

module FastRspec
  # Reads a command line by the definitions one makes for an OptionParser, which takes longer to load and
  # to set up than a small suite takes to run. It knows exact names and plain values. Everything else is
  # left to OptionParser: abbreviations, clustered letters, mistakes, --help.
  class Switches
    # `value` is what the action gets if no argument is given.
    Switch = Struct.new(:style, :type, :value, :action) do
      # The action and what to call it with, or nil if that is more than we know how to read.
      def with(argument, others)
        return if argument && (style == :none || argument.start_with?('='))

        argument ||= argument_from(others)
        return ([action, value] unless style == :required) if argument.nil?
        return [action, argument] unless type

        [action, argument.to_i] if argument.match?(INTEGER)
      end

      private

      def argument_from(others)
        others.shift if style == :required || (style == :placed && !others.first.to_s.match?(/\A(?:-.|\z)/))
      end
    end

    DEFINITION = /\A(--\[no-\]|--|-)([^\s=\[]+)(.*)\z/m
    INTEGER = /\A(?:0|[1-9]\d*)\z/

    # By name, without dashes, as in OptionParser's own list.
    attr_reader :short, :long

    # Definitions may set how --help looks.
    attr_accessor :program_name, :version, :banner, :summary_width

    def initialize
      @short = {}
      @long = {}
      yield self
    end

    def on(*definition, &action)
      return if definition.include?('--help') # prints the parser

      names = definition.grep(String).filter_map { |text| DEFINITION.match(text)&.captures }
      style = names.map { |_dashes, _name, argument| style_of(argument) }.find { |kind| kind != :none } || :none
      type = definition.find { |part| part == Integer }
      switch = Switch.new(style, type, default_of(style, names.map(&:first)), action)
      names.each { |dashes, name, _argument| add(dashes, name, switch) }
    end

    def separator(_text) = nil
    def top = self

    # Calls the actions of the options in `args` and returns the other arguments; or does nothing and returns
    # nil if OptionParser has to read them.
    def read(args)
      return if ENV.key?('POSIXLY_CORRECT')

      calls = []
      rest = []
      args = args.dup
      while (arg = args.shift)
        break rest.concat(args) if arg == '--'
        next rest << arg unless arg.start_with?('-') && arg != '-'

        calls << (call(arg, args) || return)
      end
      calls.each { |action, value| action&.call(value) }
      rest
    end

    private

    # As OptionParser guesses it from what follows the name.
    def style_of(argument)
      case argument
      when '' then :none
      when /\A=?\[/ then :optional
      when /\A\s+\[/ then :placed
      else :required
      end
    end

    def default_of(style, dashes) = (true if style == :none || (style == :optional && dashes.include?('--[no-]')))

    def add(dashes, name, switch)
      return @short[name] = switch if dashes == '-'

      @long[name] = switch
      @long["no-#{name}"] = Switch.new(:none, nil, false, switch.action) if dashes == '--[no-]'
    end

    # An option's action with its value, which may be the next of `others`.
    def call(arg, others)
      name, argument = arg.start_with?('--') ? arg[2..].split('=', 2) : [arg[1], arg[2..]]
      return if argument == '' && arg.start_with?('--') # `--name=` has a value, an empty one

      switch = (arg.start_with?('--') ? @long : @short)[name]
      switch&.with(argument == '' ? nil : argument, others)
    end
  end
end
