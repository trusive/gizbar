require_relative "base"

module Gizbar
  module Dialects
    # The dialect for a bank nobody has written one for yet.
    #
    # It makes no claim about the structure of the description and reads nothing
    # out of it. The text is handed back whole as the title, with the format's
    # line wrapping removed, and every field that would need interpretation stays
    # nil. A statement still imports, still balances, and still deduplicates —
    # only the decomposition is missing.
    #
    # This is what makes an unrecognised bank a smaller problem than it looks.
    # Reconciling on amount, date and title alone is worse than reconciling on a
    # counterparty account, but it is not nothing, and it buys time to write the
    # dialect properly instead of under pressure.
    class Generic < Base
      self.dialect_name = :generic

      # Never chosen by detection: it is the fallback, so claiming to recognise
      # anything would stop a real dialect from being tried.
      def self.recognises?(_details)
        false
      end

      def call(details, context)
        blank_result(context).merge(
          title: flatten(details),
          # Not a failure. This dialect does exactly what it promises, so it does
          # not inflate Statement#unparsed_ratio, which exists to warn that a
          # bank changed a format somebody had already decoded.
          parsed: true
        )
      end

      private

      def flatten(details)
        return "" if details.nil?

        details.gsub(/\s*\R\s*/, " ").strip
      end
    end
  end
end
