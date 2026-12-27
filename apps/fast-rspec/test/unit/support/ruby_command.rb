# frozen_string_literal: true

require 'open3'
require 'rbconfig'

# Runs a `ruby` command and returns what it printed to both streams and its status, as Open3.capture3 does.
#
# On JRuby that is no process of its own. A JVM can run several Rubies, each with an environment, a directory,
# constants, threads and exit handlers of its own, and `jruby` itself starts one by the same method. It takes 1.5 s of
# CPU time there and 10 s in a new JVM, which has to load everything again. What belongs to the process, such as
# signals, or the streams of programs that it starts, needs a real one: `own_process: true`. So does the message of
# an exception that ends the program, which JRuby prints to the stderr of the process, and an `exit!` that is to
# keep exit handlers from running.
module RubyCommand
  Status = Struct.new(:exitstatus) do
    def success? = exitstatus.zero?
  end

  module_function

  def capture(env, *arguments, chdir: Dir.pwd, own_process: RUBY_ENGINE != 'jruby')
    return Open3.capture3(env, RbConfig.ruby, *arguments, chdir: chdir) if own_process

    in_this_jvm(ENV.to_h.merge(env).compact, arguments, chdir)
  end

  def in_this_jvm(env, arguments, directory)
    require 'jruby'
    streams = Array.new(2) { java.io.ByteArrayOutputStream.new }
    config = settings(streams, env, directory)
    # It would look for a relative one in this process's directory.
    arguments = arguments.map { |word| word.start_with?('-I') ? "-I#{File.expand_path(word[2..], directory)}" : word }
    status = org.jruby.Main.new(config).run(arguments.to_java(:string)).status
    [*streams.map { |stream| text(stream) }, Status.new(status)]
  end

  def settings(streams, env, directory)
    org.jruby.RubyInstanceConfig.new.tap do |config|
      config.input = java.io.ByteArrayInputStream.new(''.to_java_bytes)
      config.output, config.error = streams.map { |stream| java.io.PrintStream.new(stream) }
      config.hard_exit = false # or `exit!` would end this process
      config.environment = env
      config.current_directory = directory
    end
  end

  def text(stream) = String.from_java_bytes(stream.to_byte_array).force_encoding(Encoding.default_external)
end
