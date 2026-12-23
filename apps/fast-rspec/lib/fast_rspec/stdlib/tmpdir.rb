# frozen_string_literal: true

require_relative 'late_methods'

FastRspec::LateMethods.add(Dir.singleton_class, 'tmpdir', :mktmpdir, :tmpdir)
Dir.autoload(:Tmpname, 'tmpdir')
