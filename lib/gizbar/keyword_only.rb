module Gizbar
  # `Data.define` builds a `new` that accepts positional *or* keyword arguments.
  # The contracts here opt out of the positional half.
  #
  # These objects are the public API, and their field lists grow as more formats
  # are supported — that is the point of designing from the union of formats
  # rather than their intersection. Adding a nullable field has to stay a minor
  # release. It would not be one if callers could construct positionally, because
  # every such call site would silently shift by one.
  #
  # Prepended to the singleton class rather than defined as `self.new`, because
  # `Data.define` puts `new` on the singleton itself and a plain override would
  # have no `super` to call.
  # @api private
  module KeywordOnly
    def new(*positional, **keywords)
      unless positional.empty?
        raise ArgumentError,
              "#{name} takes keyword arguments only, so that adding a field " \
              "stays a minor release rather than breaking every caller"
      end

      super(**keywords)
    end
  end
end
