# frozen_string_literal: true

# Writes scripts for tests that run in threads of one process, as those of `parallelize_me!` do on TruffleRuby.
module ScriptFiles
  WRITE = 'cat > "$0" && chmod 755 "$0"'

  # Another process does it. One that a thread starts while this one has the file open would inherit that, and as
  # long as it does, Linux refuses to run the script: "Text file busy".
  def write_script(path, content)
    IO.popen(['sh', '-c', WRITE, path], 'w') { |input| input << content }
    raise "#{path} is not written" unless File.executable?(path)
  end
end
