# frozen_string_literal: true

# A spec file that describes one of upstream's private classes beside the public one would not
# load at all, and take its other examples with it. An empty class in place of each makes those
# examples fail one by one, where they are counted. ORACLE_NAMESPACE is the library's module.
# Ruby asks for a private constant of ours here too: that one stays what it is.
module PrivateConstants
  NAMESPACE = /\A#{Regexp.escape(ENV.fetch('ORACLE_NAMESPACE'))}(?:::|\z)/

  def const_missing(name)
    return super unless NAMESPACE.match?(to_s)
    return const_get(name, false) if const_defined?(name, false)

    const_set(name, Class.new)
  end
end
Module.prepend(PrivateConstants)
