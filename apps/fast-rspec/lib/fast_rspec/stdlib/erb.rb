# frozen_string_literal: true

# What `autoload :ERB` loads: not `erb` itself, as parts of the library, which may be loaded alone,
# come here when they open the class. One is an extension, `erb/escape`, which erubi requires.
class ERB
  verbose = $VERBOSE
  $VERBOSE = nil # Ruby warns about a file that is required while it is being loaded, as all these may be.
  begin
    require 'erb/escape'
  rescue LoadError
    # Only CRuby has it.
  else
    loading = !const_defined?(:Escape, false)
  end

  if loading
    # The rest needs what the extension is about to define.
    autoload :Compiler,  'erb/compiler'
    autoload :DefMethod, 'erb/def_method'
    autoload :Util,      'erb/util'

    def self.new(...)
      require 'erb'
      super
    end
  else
    require 'erb'
  end
ensure
  $VERBOSE = verbose
end
