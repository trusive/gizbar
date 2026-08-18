require "gizbar"

require "minitest/autorun"

# Builders for the contracts, so a test that cares about two fields does not have
# to spell out the other twenty-three. Every field has a value that is obviously
# fabricated: no account number, tax identifier or name anywhere in this suite
# comes from a real statement.
module Builders
  ACCOUNT_IBAN = "PL2210000001000000000000000001".freeze
  COUNTERPARTY_IBAN = "PL6510000002000000000000000011".freeze

  FIXTURES = File.expand_path("fixtures", __dir__).freeze

  # Fixtures are read as raw bytes. They are written with CRLF endings and a
  # declared encoding, and reading them any other way would quietly test
  # something the parser will never be given.
  def fixture(path)
    File.binread(File.join(FIXTURES, path)).force_encoding(Encoding::UTF_8)
  end

  def money(amount, currency = "PLN")
    Gizbar::Money.new(amount: BigDecimal(amount.to_s), currency: currency)
  end

  def build_balance(**overrides)
    amount = overrides.delete(:amount)
    currency = overrides.delete(:currency)
    default = money(amount || 0, currency || "PLN")

    Gizbar::Balance.new(**{
      date: Date.new(2026, 7, 1),
      money: default,
      credit_debit: :credit
    }.merge(overrides))
  end

  def build_transaction(**overrides)
    amount = overrides.delete(:amount)
    currency = overrides.delete(:currency)
    overrides[:money] ||= money(amount || "100.00", currency || "PLN") if amount || currency

    Gizbar::Transaction.new(**{
      date: Date.new(2026, 7, 1),
      entry_date: Date.new(2026, 7, 1),
      money: money("100.00"),
      credit_debit: :credit,
      original_money: nil,
      exchange_rate: nil,
      status: :booked,
      operation: :transfer,
      operation_code: "150",
      operation_code_description: "PRZELEW ZEWNĘTRZNY PRZY",
      purpose_code: nil,
      counterparty_name: "PRZYKLAD SPOLKA Z O.O.",
      counterparty_address: "UL. TESTOWA 1 00-001 WARSZAWA",
      counterparty_iban: COUNTERPARTY_IBAN,
      title: "FV 1/2026",
      invoice_number: nil,
      payer_tax_id: nil,
      mandate_reference: nil,
      vat_money: nil,
      remittance_tags: {},
      bank_reference: nil,
      customer_reference: "00000000001",
      end_to_end_id: nil,
      idempotency_key: "0" * 64,
      idempotency_strategy: :reference,
      group_key: nil,
      reversal: false,
      source_format: :mt940,
      source_dialect: :mbank_retail,
      gizbar_version: Gizbar::VERSION,
      raw: ":61:2607010701C100,00S15000000000001"
    }.merge(overrides))
  end

  def build_statement(**overrides)
    transactions = overrides.delete(:transactions) || []
    closing = overrides.delete(:closing_balance) || balance_for(net_of(transactions))

    Gizbar::Statement.new(**{
      account_number: ACCOUNT_IBAN,
      account_iban: ACCOUNT_IBAN,
      number: "260701",
      sequence: nil,
      currency: "PLN",
      opening_balance: build_balance,
      closing_balance: closing,
      available_balance: nil,
      period_start: Date.new(2026, 7, 1),
      period_end: Date.new(2026, 7, 31),
      transactions: transactions,
      source_format: :mt940,
      source_dialect: :mbank_retail,
      gizbar_version: Gizbar::VERSION,
      unparsed_count: 0,
      balances_corrected: false,
      raw: ":20:MT940"
    }.merge(overrides))
  end

  # Net movement of a set of transactions, signed.
  def net_of(transactions)
    transactions.sum(Gizbar::Money.zero("PLN"), &:signed_money)
  end

  # A balance carrying a signed amount, so tests about something other than
  # balancing do not have to work out the direction themselves.
  def balance_for(signed, date: Date.new(2026, 7, 31))
    build_balance(
      date: date,
      money: signed.abs,
      credit_debit: signed.negative? ? :debit : :credit
    )
  end
end

module Minitest
  class Test
    include Builders
  end
end
