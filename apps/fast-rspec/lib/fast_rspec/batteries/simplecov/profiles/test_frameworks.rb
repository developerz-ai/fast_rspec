# frozen_string_literal: true

SimpleCov.profiles.define(:test_frameworks) { skip %r{\A(test|features|spec|autotest)/} }
