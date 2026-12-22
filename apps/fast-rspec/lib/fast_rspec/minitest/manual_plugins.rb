# frozen_string_literal: true

require_relative '../minitest'

# Turns plugin discovery off; `Minitest.load :name` loads the ones you want.
if Minitest.legacy_api?
  ARGV << '--no-plugins'
  Minitest.singleton_class.alias_method :load, :load_by_name
else
  warn "This file is no longer necessary. Called from #{caller(1..1).first}"
end
