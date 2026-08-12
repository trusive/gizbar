require "test_helper"

class NormalizeTest < Minitest::Test
  def test_text_collapses_whitespace_and_trims
    assert_equal "FV 0002/2026", Gizbar::Normalize.text("  FV   0002/2026 ")
  end

  def test_text_passes_nil_through
    assert_nil Gizbar::Normalize.text(nil)
  end

  # What a fixed-width format breaks, normalising does not fix. mBank wraps a
  # name at 27 characters and can leave a space inside a word or drop its last
  # letter; collapsing whitespace closes the gap but the letter stays gone. The
  # test states the limit rather than pretending it is not there.
  def test_text_does_not_repair_a_word_the_bank_broke
    wrapped = "'PRZYKLAD' SPOLKA Z OGRANICZON A ODPOWIEDZIALNOSCI"

    assert_equal wrapped, Gizbar::Normalize.text(wrapped)
  end

  def test_name_folds_case
    assert_equal "przyklad spolka z o.o.", Gizbar::Normalize.name("PRZYKLAD  SPOLKA Z O.O. ")
  end

  def test_name_folds_polish_diacritics
    assert_equal "spółka", Gizbar::Normalize.name("SPÓŁKA")
  end

  def test_iban_strips_separators_and_upcases
    assert_equal "PL2210000001000000000000000001",
                 Gizbar::Normalize.iban("pl22 1000 0001 0000 0000 0000 0000 01")
  end

  # mBank writes a bare "PL" in the counterparty account subfield when there is
  # no counterparty account, which must not travel any further looking like one.
  def test_iban_refuses_a_country_code_on_its_own
    assert_nil Gizbar::Normalize.iban("PL")
  end

  def test_iban_passes_nil_through
    assert_nil Gizbar::Normalize.iban(nil)
  end

  def test_valid_iban_checks_the_check_digits
    assert Gizbar::Normalize.valid_iban?("PL2210000001000000000000000001")
    refute Gizbar::Normalize.valid_iban?("PL2310000001000000000000000001")
  end

  def test_valid_iban_is_false_for_anything_that_is_not_one
    refute Gizbar::Normalize.valid_iban?(nil)
    refute Gizbar::Normalize.valid_iban?("PL")
    refute Gizbar::Normalize.valid_iban?("")
  end

  def test_tax_id_strips_separators
    assert_equal "1234567890", Gizbar::Normalize.tax_id(" 123-456-78-90 ")
  end

  def test_tax_id_keeps_foreign_identifiers_it_cannot_validate
    assert_equal "DE123456789", Gizbar::Normalize.tax_id("DE 123456789")
  end

  def test_tax_id_treats_an_empty_field_as_absent
    assert_nil Gizbar::Normalize.tax_id("   ")
    assert_nil Gizbar::Normalize.tax_id(nil)
  end
end
