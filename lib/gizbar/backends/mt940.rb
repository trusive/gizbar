require "bigdecimal"
require "digest"

# cmxl is required here and nowhere else. It parses MT940 syntax — splitting
# fields, grouping entries under a statement, tokenising subfields — and does
# that well. Everything it infers beyond syntax is bypassed:
#
#   * `amount` is a Float. Summing the 498 entries of the statement this backend
#     was written against leaves a residue of about 2.5e-12, which is enough to
#     fail Statement#balanced?. Amounts are rebuilt as BigDecimal from the
#     original string.
#   * `name` joins two subfields with a space, which is right for the German
#     convention it implements — two separate name lines — and wrong for a bank
#     that hard-wraps one string across them.
#   * `information` concatenates by the same convention, which on a bank that
#     uses those subfield numbers differently glues an account number onto the
#     end of the title.
#
# Nothing here writes to Cmxl.config or registers a field class. Both are
# process-global in cmxl, so a library that touched them at load time would
# change how every other consumer in the same process parses, and collide with
# the next library that did the same. Options are passed per call instead, and
# what cannot be passed per call is done before cmxl sees the input.
require "cmxl"

require_relative "../dialects"
require_relative "../normalize"

module Gizbar
  module Backends
    # Reads MT940 and hands each description to a dialect.
    class Mt940
      FORMAT = :mt940

      # The end-of-statement marker: a line consisting of a hyphen. Passed
      # explicitly on every call so that the value in Cmxl.config, which any
      # other library in the process can have changed, does not decide it.
      STATEMENT_SEPARATOR = /\R+-[^\n\r]*\R*/m

      # MT940's way of saying the account holder gave no reference.
      NONREF = "NONREF".freeze

      # :61: carries a 4 character transaction type — one of N, F or S, then the
      # bank's own three character code.
      TYPE_CODE = /\A[NFS](?<code>.{3})\z/

      def initialize(dialect: :auto)
        @requested_dialect = dialect
      end

      # @param input [String] the statement file's contents
      # @param encoding [String, nil] the input's encoding, when it is not UTF-8
      # @return [Array<Gizbar::Statement>]
      def call(input, encoding: nil)
        source = prepare(input, encoding)
        statements = Cmxl.parse(source, encoding: "UTF-8", statement_separator: STATEMENT_SEPARATOR)
        dialect = Dialects.build(resolve_dialect(statements))

        statements.map { |statement| build_statement(statement, dialect) }
      end

      private

      def prepare(input, encoding)
        source = String(input).dup

        # The encoding is never guessed. cmxl reaches for a character set
        # detector when it is not told, and detectors are unreliable on short
        # inputs containing Polish diacritics — the failure being a statement
        # that parses cleanly with mangled counterparty names.
        source = if encoding
                   source.force_encoding(encoding).encode(Encoding::UTF_8)
                 else
                   source.force_encoding(Encoding::UTF_8)
                 end

        unless source.valid_encoding?
          raise MalformedInputError,
                "Input is not valid UTF-8. Pass encoding: to say what it is; it is not " \
                "guessed, because guessing gets Polish diacritics wrong often enough to matter."
        end

        # cmxl strips SWIFT headers according to a process-global setting. Doing
        # it here makes the result the same whatever that setting happens to be,
        # and it is a no-op on input that never had any.
        source.sub(/\A.*?(?=^:)/m, "").strip
      end

      def resolve_dialect(statements)
        return @requested_dialect unless @requested_dialect == :auto

        samples = statements.flat_map { |statement| statement.transactions.map { |t| raw_details(t) } }
        Dialects.detect(samples.compact)
      end

      def build_statement(statement, dialect)
        opening = build_balance(statement.opening_balance, ":60F:")
        closing = build_balance(statement.closing_balance, ":62F:")
        account = account_number(statement)
        built = build_transactions(statement, dialect, opening.currency, account)
        transactions = built.map(&:first)

        assert_nothing_dropped(statement, transactions)

        Statement.new(
          **statement_identity(statement, account),
          currency: opening.currency,
          opening_balance: opening,
          closing_balance: closing,
          available_balance: statement.available_balance && build_balance(statement.available_balance, ":64:"),
          period_start: opening.date,
          period_end: closing.date,
          transactions: transactions,
          source_format: FORMAT,
          source_dialect: dialect.class.dialect_name,
          gizbar_version: VERSION,
          unparsed_count: unparsed_count(built),
          balances_corrected: false,
          raw: statement.source
        )
      end

      def statement_identity(statement, account)
        number, sequence = statement_number(statement).split("/", 2)

        {
          account_number: account,
          account_iban: Normalize.iban(account),
          number: number,
          sequence: sequence
        }
      end

      # :28C: is a statement number, optionally with a sequence after a slash.
      # Not every dialect treats it as a number: mBank's retail MT940 writes the
      # period's start date there.
      def statement_number(statement)
        field = statement.field(28)
        field ? field.source.to_s.strip : ""
      end

      # :25: writes the account after a slash, sometimes with a currency after
      # another one. Only the account itself is wanted, verbatim.
      def account_number(statement)
        identification = statement.account_identification
        raise MalformedInputError, "Statement has no :25: account identification" if identification.nil?

        identification.source.to_s.delete_prefix("/").strip
      end

      def build_balance(field, tag)
        if field.nil?
          raise MalformedInputError,
                "Statement has no #{tag} balance. A statement continued across pages carries " \
                ":60M: and :62M: instead, and its pages have to be joined before parsing."
        end

        Balance.new(
          date: field.date,
          money: Money.new(amount: decimal(field.data["amount"]), currency: field.currency),
          credit_debit: field.data["funds_code"] == "D" ? :debit : :credit
        )
      end

      def build_transactions(statement, dialect, currency, account)
        statement.transactions.map do |transaction|
          build_transaction(transaction, dialect, currency, account)
        end
      end

      # @return [Array(Gizbar::Transaction, Boolean)] the entry, and whether the
      #   dialect made sense of its description
      def build_transaction(transaction, dialect, currency, account)
        context = transaction_context(transaction, currency, account)
        details = raw_details(transaction)
        decomposed = dialect.call(details, context)

        built = Transaction.new(
          **context.slice(:date, :money, :credit_debit),
          entry_date: transaction.entry_date || context[:date],
          # MT940 states none of these. It reports a booked amount with no note
          # of what it was converted from, and it has no concept of an entry that
          # is not yet booked.
          original_money: nil,
          exchange_rate: nil,
          status: :booked,
          end_to_end_id: nil,
          **decomposed.slice(*Dialects::Base::CONTRACT_FIELDS),
          bank_reference: presence(transaction.data["bank_reference"]),
          customer_reference: customer_reference(transaction),
          **idempotency(transaction, context, details),
          reversal: transaction.reversal?,
          source_format: FORMAT,
          source_dialect: dialect.class.dialect_name,
          gizbar_version: VERSION,
          raw: raw_entry(transaction, details)
        )

        [built, decomposed[:parsed]]
      end

      def transaction_context(transaction, currency, account)
        amount = transaction.data["amount"]
        if amount.nil?
          raise MalformedInputError,
                "Could not read an amount from :61:#{transaction.source.inspect}"
        end

        {
          date: transaction.date,
          money: Money.new(amount: decimal(amount), currency: currency),
          credit_debit: credit_debit(transaction),
          currency: currency,
          operation_code: type_code(transaction),
          account_number: account
        }
      end

      # The mark on :61: can carry a prefix: R for a reversal, E for an entry
      # only expected. E leaves the direction alone, R turns it round - undoing
      # a credit takes the money back out, and undoing a debit puts it back in.
      # cmxl reads the mark by substring, so it answers RC as a credit and RD as
      # a debit, which is inverted for the one prefix that changes the answer.
      #
      # Booking a reversed payment as an incoming one is the kind of mistake
      # that settles an invoice with money that went back to the customer.
      def credit_debit(transaction)
        credit = transaction.credit?
        credit = !credit if transaction.reversal?
        credit ? :credit : :debit
      end

      def type_code(transaction)
        match = TYPE_CODE.match(transaction.data["swift_code"].to_s)
        match && match[:code]
      end

      def customer_reference(transaction)
        reference = presence(transaction.data["reference"])
        reference == NONREF ? nil : reference
      end

      # Deduplication across repeated and overlapping imports.
      #
      # The value date is part of the key on purpose. It makes the key survive
      # the bank restarting its entry counter, whatever period it restarts it
      # over, because a counter does not repeat within one day. That matters more
      # than it sounds: nobody knows what mBank's counter is scoped to.
      #
      # Hashing the description instead was the obvious alternative and is worse
      # for the case this exists for. A bank re-exporting the same entry with
      # different padding would produce a different hash and a duplicate import,
      # which is precisely what overlapping downloads would trigger.
      #
      # Without a reference there is nothing stable to hold on to and the
      # description has to serve, which is why the strategy travels with the key.
      def idempotency(transaction, context, details)
        reference = customer_reference(transaction) || presence(transaction.data["bank_reference"])
        strategy = reference ? :reference : :content
        parts = [
          "gizbar", "idempotency", "v1",
          context[:account_number], context[:date], context[:credit_debit],
          context[:money].amount.to_s("F"), context[:money].currency,
          reference || Digest::SHA256.hexdigest(details.to_s)
        ]

        { idempotency_key: Digest::SHA256.hexdigest(parts.join("|")), idempotency_strategy: strategy }
      end

      def raw_details(transaction)
        transaction.details&.source
      end

      # Reassembled rather than sliced out of the input: the tags are put back,
      # and the carriage returns of CRLF endings are gone because the field
      # parser removes them. mBank writes :86: twice and only the second carries
      # anything, so what comes back is the one that was actually read.
      def raw_entry(transaction, details)
        [":61:#{transaction.source}", details && ":86:#{details}"].compact.join("\n")
      end

      # cmxl skips a line it cannot recognise when a process-global setting says
      # to, and a statement missing one entry still looks perfectly well formed.
      # Counting the :61: lines in the input is independent of that setting.
      def assert_nothing_dropped(statement, transactions)
        written = statement.source.scan(/^:61:/).size
        return if written == transactions.size

        raise MalformedInputError,
              "Statement lists #{written} :61: lines but #{transactions.size} were read. " \
              "An entry was dropped, which means the statement would import incomplete."
      end

      def unparsed_count(built)
        built.count { |(_, parsed)| !parsed }
      end

      def decimal(value)
        BigDecimal(value.tr(",", "."))
      end

      def presence(value)
        value.nil? || value.empty? ? nil : value
      end
    end
  end
end
