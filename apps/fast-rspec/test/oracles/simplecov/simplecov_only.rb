# frozen_string_literal: true

# Loaded after support/compat_shadow.rb, whose check for upstream files stays in force: takes
# lib/compat off the load path again, so the installed RSpec runs the specs. The shims under
# test are in the workspace's own lib/.
$LOAD_PATH.delete(File.expand_path('../../../lib/compat', __dir__))
