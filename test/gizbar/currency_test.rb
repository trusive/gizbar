require "test_helper"

# Totals add amounts together, so they are only meaningful if the amounts are in
# the same currency. MT940 cannot break that — :61: has no currency and the
# backend copies the statement's onto every entry — but CAMT.053 carries one per
# entry, so the invariant is enforced rather than assumed.
class CurrencyGuardTest < Minitest::Test
  def mixed_statement
    build_statement(transactions: [
                      build_transaction(amount: BigDecimal("100"), currency: "PLN"),
                      build_transaction(amount: BigDecimal("50"), currency: "EUR")
                    ],
                    closing_balance: build_balance(amount: BigDecimal("150")))
  end

  def test_a_foreign_amount_is_refused_rather_than_added
    error = assert_raises(Gizbar::CurrencyMismatchError) { mixed_statement.credit_total }

    assert_match(/is in PLN/, error.message)
    assert_match(/EUR/, error.message)
  end

  # Without the guard this returned true: 100 PLN + 50 EUR = 150 against a
  # 150 PLN closing balance. The one check that proves nothing was lost would
  # have been answering a question nobody asked.
  def test_the_balance_check_refuses_too
    assert_raises(Gizbar::CurrencyMismatchError) { mixed_statement.balanced? }
  end

  def test_the_error_names_the_entries_that_do_not_belong
    error = assert_raises(Gizbar::CurrencyMismatchError) { mixed_statement.net_total }

    assert_equal 1, error.offending.size
    assert_equal "EUR", error.offending.first.currency
  end

  # A converted payment is not a mismatch. Its booked amount is in the account's
  # currency and what it was converted from sits beside it, so totals stay
  # addable and the detail is not lost.
  def test_a_converted_payment_is_not_a_mismatch
    statement = build_statement(transactions: [
                                  build_transaction(
                                    amount: BigDecimal("432.10"), currency: "PLN",
                                    original_amount: BigDecimal("100.00"), original_currency: "EUR",
                                    exchange_rate: BigDecimal("4.3210")
                                  )
                                ])

    assert_predicate statement, :balanced?
    assert_equal BigDecimal("432.10"), statement.credit_total
    assert_equal BigDecimal("100.00"), statement.transactions.first.original_amount
  end
end

# A pending entry is not in the closing balance yet, so counting it would make
# the balance check fail on a statement that is perfectly correct.
class EntryStatusTest < Minitest::Test
  def statement_with_a_pending_entry
    build_statement(
      opening_balance: build_balance(amount: BigDecimal("0")),
      closing_balance: build_balance(amount: BigDecimal("100")),
      transactions: [
        build_transaction(amount: BigDecimal("100"), status: :booked),
        build_transaction(amount: BigDecimal("70"), status: :pending)
      ]
    )
  end

  def test_pending_entries_stay_out_of_the_totals
    assert_equal BigDecimal("100"), statement_with_a_pending_entry.credit_total
    assert_predicate statement_with_a_pending_entry, :balanced?
  end

  def test_pending_entries_are_still_returned
    assert_equal 2, statement_with_a_pending_entry.transactions.size
    assert_equal 1, statement_with_a_pending_entry.booked_transactions.size
  end

  # MT940 has no notion of a pending entry, so everything it produces is booked
  # and the distinction changes nothing for it.
  def test_mt940_reports_everything_as_booked
    statement = Gizbar.parse(fixture("mbank_retail/statement.sta")).first

    assert_equal [:booked], statement.transactions.map(&:status).uniq
  end

  def test_a_foreign_currency_entry_that_is_not_booked_is_not_a_mismatch
    statement = build_statement(
      opening_balance: build_balance(amount: BigDecimal("0")),
      closing_balance: build_balance(amount: BigDecimal("100")),
      transactions: [
        build_transaction(amount: BigDecimal("100"), status: :booked),
        build_transaction(amount: BigDecimal("70"), currency: "EUR", status: :pending)
      ]
    )

    assert_predicate statement, :balanced?
  end
end
