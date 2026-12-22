# frozen_string_literal: true

# Libraries that take some care to load late: they open their class in more than one file, and each
# of those, required by hand, comes to the autoload while it is being loaded.

# Before Ruby 4.0, TruffleRuby's cgi/escape only requires the other.
autoload :CGI, RUBY_ENGINE == 'truffleruby' && RUBY_VERSION < '4' ? 'cgi/util' : 'cgi/escape'
autoload :ERB, 'fast_rspec/stdlib/erb'
