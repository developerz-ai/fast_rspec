# frozen_string_literal: true

# Shell completion of test names. For bash:
#
#   complete -o bashdefault -f -C 'ruby -rminitest/complete -e ""' minitest
#
# Prints the tests in the last file on the command line that match the -n/-i/-e/-x being typed.

require 'ripper'
require 'shellwords'

words = Shellwords.split(ENV['COMP_LINE'] || ARGV.join(' '))
flag = words.rindex { |word| word.match?(/\A(?:-[niex]|--(?:name|include|exclude))/) }
file = words.reverse.find { |word| File.file?(word) }

if flag && file
  attached = words[flag][/\A(?:-[niex]|--(?:name|include|exclude)=)(.+)/, 1]
  typed = attached || words[flag + 1] || ''
  pattern = Regexp.new(typed.delete_prefix('/').delete_suffix('/'))

  tokens = Ripper.lex(File.read(file)).reject { |_place, type, _text| type == :on_sp }
  names = tokens.each_cons(2).filter_map do |(_, type, text), (_, _, name)|
    name if type == :on_kw && text == 'def'
  end
  puts names.grep(pattern).sort
end
