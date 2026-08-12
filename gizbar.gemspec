require_relative "lib/gizbar/version"

Gem::Specification.new do |spec|
  spec.name = "gizbar"
  spec.version = Gizbar::VERSION
  spec.authors = ["Radosław Woźniak"]
  spec.email = ["184065+radwo@users.noreply.github.com"]

  spec.summary = "Bank statement parser with a format-independent contract"
  spec.description = "Reads bank statements and returns the same Statement and " \
                     "Transaction objects whatever the source format. MT940 today, " \
                     "CAMT.053 later, with per-bank dialects that decode the " \
                     "free-text description field. Amounts are BigDecimal and every " \
                     "statement is checked against its own opening and closing balance."
  spec.homepage = "https://github.com/trusive/gizbar"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"

  # No homepage_uri: spec.homepage already carries it, and rubygems warns when
  # two metadata URIs are identical because it only shows the first.
  spec.metadata["source_code_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata["bug_tracker_uri"] = "#{spec.homepage}/issues"
  # Unversioned on purpose: rubydoc.info redirects to the newest release, so
  # this never needs bumping.
  spec.metadata["documentation_uri"] = "https://rubydoc.info/gems/gizbar"
  spec.metadata["rubygems_mfa_required"] = "true"

  # .yardopts is packaged deliberately: rubydoc.info builds from the released
  # gem, not from the repository, so the options only apply if they ship.
  spec.files = Dir["lib/**/*.rb", "README.md", "CHANGELOG.md", "LICENSE.txt", ".yardopts"]
  spec.require_paths = ["lib"]

  # Money is BigDecimal throughout, never Float. bigdecimal stopped being a
  # default gem in Ruby 3.4, so it has to be asked for explicitly.
  spec.add_dependency "bigdecimal", "~> 3.1"

  # cmxl parses MT940 syntax and is loaded by the MT940 backend only, so a
  # consumer reading CAMT.053 never pays for it. It is not required from
  # lib/gizbar.rb for that reason.
  spec.add_dependency "cmxl", "~> 2.2"
end
