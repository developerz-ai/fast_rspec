# frozen_string_literal: true

require 'simplecov'

# simplecov 1.x leaves test directories out by default, and so do we. 0.22 did not, and its specs
# measure files under spec/. The spec helper of 1.x opts out the same way.
SimpleCov.remove_filter %r{\A(test|features|spec|autotest)/}
