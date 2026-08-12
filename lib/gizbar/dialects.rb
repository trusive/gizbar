require_relative "dialects/base"

module Gizbar
  # The registry of description-field dialects.
  #
  # Registration happens as each dialect file is loaded, into a hash owned by
  # this library. Nothing is written into the parsing libraries' own registries
  # or configuration: a gem that mutates another gem's global state at load time
  # changes the behaviour of every other consumer in the process and collides
  # with the next gem that does the same.
  module Dialects
    class << self
      # @return [Hash{Symbol=>Class}]
      def registry
        @registry ||= {}
      end

      def register(name, dialect_class)
        registry[name] = dialect_class
      end

      # @param name [Symbol]
      # @return [Gizbar::Dialects::Base] a new instance
      # @raise [Gizbar::UnknownDialectError]
      def build(name)
        dialect_class = registry.fetch(name) do
          raise UnknownDialectError,
                "Unknown dialect #{name.inspect}. Registered: #{registry.keys.sort.inspect}"
        end

        dialect_class.new
      end

      # Pick a dialect by the shape of the descriptions in a statement.
      #
      # Detection reads several descriptions rather than one. A statement with a
      # single entry, or whose first entry happens to be a bank fee with almost
      # no text, does not carry enough structure to tell two dialects apart. That
      # is also why {Gizbar.parse} always takes `dialect:` — on a thin statement,
      # being told beats guessing.
      #
      # @param samples [Array<String>] raw description fields
      # @param fallback [Symbol] used when nothing recognises them
      # @return [Symbol]
      def detect(samples, fallback: :generic)
        candidates = registry.reject { |name, _| name == fallback }

        winner = candidates.find do |_, dialect_class|
          samples.any? { |sample| dialect_class.recognises?(sample) }
        end

        winner ? winner.first : fallback
      end
    end
  end
end

require_relative "dialects/generic"
require_relative "dialects/mbank_retail"
