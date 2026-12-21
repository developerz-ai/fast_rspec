# frozen_string_literal: true

# rspec highlights code if coderay happens to be installed, which must not decide these tests.
module WithoutCodeRay
  private

  def require(path)
    raise LoadError, "cannot load such file -- #{path}" if path == 'coderay'

    super
  end
end

Object.prepend(WithoutCodeRay)
