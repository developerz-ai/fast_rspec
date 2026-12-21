# frozen_string_literal: true

# Nested autoloads rather than requires: this file also runs when addressable/uri.rb itself is
# being loaded and opens `module Addressable`.
module Addressable
  autoload :URI,      'addressable/uri'
  autoload :Template, 'addressable/template'
  autoload :VERSION,  'addressable/version'
end
