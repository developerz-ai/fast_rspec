# frozen_string_literal: true

require 'fileutils'
require 'stringio'
require 'tmpdir'

# What `fast_rspec doctor` says about a project made of these files, in a bundle made up for it.
module DoctorExamination
  NOTHING = { named: [], unrequired: [], elsewhere: {}, versions: {}, needs: {}, load_path: [] }.freeze

  private

  def examine(files, **)
    Dir.mktmpdir do |root|
      files.each do |name, content|
        FileUtils.mkdir_p(File.dirname(File.join(root, name)))
        File.write(File.join(root, name), content)
      end
      examine_in(root, **)
    end
  end

  def examine_in(root, starts_over: true, **bundle)
    out = StringIO.new
    bundle = FastRspec::Doctor::Bundle.new(**NOTHING, **bundle)
    [FastRspec::Doctor.new(root: root, bundle: bundle, starts_over: starts_over, out: out).run, out.string]
  end
end
