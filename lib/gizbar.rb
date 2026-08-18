require "bigdecimal"
require "date"

require_relative "gizbar/version"
require_relative "gizbar/errors"
require_relative "gizbar/keyword_only"
require_relative "gizbar/money"
require_relative "gizbar/balance"
require_relative "gizbar/transaction"
require_relative "gizbar/statement"
require_relative "gizbar/normalize"
require_relative "gizbar/dialects"

# Deliberately no `require "cmxl"` and no `require "nokogiri"` here. Each backend
# loads its own parsing library the first time that backend is used, so a
# consumer reading only CAMT.053 never loads the MT940 stack, and vice versa.
module Gizbar
  # Format name to the file that implements it and the class it defines.
  # @api private
  BACKENDS = {
    mt940: ["gizbar/backends/mt940", :Mt940]
  }.freeze

  # Enough of the input to tell formats apart. Detection reads the beginning of
  # the file, which is where every format this library reads announces itself.
  # @api private
  DETECTION_WINDOW = 4096

  class << self
    # Read a bank statement file.
    #
    # @param input [String] the file's contents
    # @param format [Symbol] :auto, or one of {BACKENDS}' keys. Naming it skips
    #   detection.
    # @param dialect [Symbol] :auto, or a registered dialect name. Naming it
    #   skips detection, which is worth doing on a statement with few entries:
    #   two banks' descriptions can look alike until there are several to
    #   compare.
    # @param encoding [String, nil] the input's encoding when it is not UTF-8.
    #   Say so rather than leaving it out — it is never guessed.
    # @param correct_inverted_balances [Boolean] accept a statement whose two
    #   balances move by the exact opposite of its entries, reading their C/D
    #   markers the other way round so that it adds up.
    #
    #   Off by default, because it is this library deciding what a bank meant.
    #   It is narrow: it can only fire on a file that already contradicts
    #   itself, it never touches a sound one, and a statement it corrects says
    #   so through {Gizbar::Statement#balances_corrected}. mBank's retail export
    #   writes D where an account is in funds and C where it is overdrawn, which
    #   is what this exists for; every entry in those files is correct and only
    #   the first and last line of the statement are wrong.
    #
    #   The entries are never touched, whatever this is set to.
    #
    # @return [Array<Gizbar::Statement>] one per statement in the file. Files
    #   holding a month of daily statements contain many.
    #
    # @raise [Gizbar::UnbalancedStatementError] when a statement's opening
    #   balance plus its entries does not come to its closing balance. Nothing is
    #   returned in that case, deliberately: the arithmetic not adding up means
    #   an entry was lost or misread, and a caller booking payments against
    #   invoices is better off failing the import than reconciling against
    #   numbers that are already wrong. The statement is on the exception for
    #   inspection.
    # @raise [Gizbar::UnknownFormatError] when the input matches no known format
    # @raise [Gizbar::MalformedInputError] when the format is recognised but the
    #   input is structurally broken
    def parse(input, format: :auto, dialect: :auto, encoding: nil, correct_inverted_balances: false)
      backend = backend_for(format, input).new(dialect: dialect)
      statements = backend.call(input, encoding: encoding)

      statements.map do |statement|
        statement = statement.with_balances_corrected if correct_inverted_balances && statement.balances_inverted?
        raise UnbalancedStatementError, statement unless statement.balanced?

        statement
      end
    end

    private

    def backend_for(format, input)
      resolved = format == :auto ? detect_format(input) : format
      path, class_name = BACKENDS.fetch(resolved) do
        raise UnknownFormatError,
              "Unknown format #{resolved.inspect}. Supported: #{BACKENDS.keys.sort.inspect}"
      end

      require_relative path
      Backends.const_get(class_name)
    end

    # MT940 is a sequence of colon-delimited tags and announces itself on its
    # first line. CAMT.053 will be XML, which is as easy to tell apart, so this
    # stays a matter of looking rather than of trying each backend in turn.
    def detect_format(input)
      sample = String(input)[0, DETECTION_WINDOW].to_s
      return :mt940 if sample.match?(/^:\d{2}[A-Z]?:/)

      raise UnknownFormatError,
            "Could not tell what format this is. Supported: #{BACKENDS.keys.sort.inspect}. " \
            "Pass format: to say which it is."
    end
  end
end
