# frozen_string_literal: true
require "minitest/autorun"
require "fileutils"
require "tmpdir"
require_relative "../lib/ocran/gem_spec_queryable"

# Unit tests for Ocran::GemSpecQueryable#find_gem_files. They use a gem
# directory made up in a temporary directory, so no installed gem is needed.
class TestGemSpecQueryable < Minitest::Test
  def with_gem
    Dir.mktmpdir do |dir|
      gem_dir = File.join(dir, "gems", "demo-1.0")
      %w[lib/demo.rb lib/demo/extra.rb data/table.txt README.md].each do |rel|
        path = File.join(gem_dir, rel)
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, rel)
      end

      spec = Gem::Specification.new do |s|
        s.name = "demo"
        s.version = "1.0"
        # A listed file the installed gem does not have is skipped.
        s.files = %w[lib/demo.rb data/table.txt missing.rb]
      end
      spec.define_singleton_method(:gem_dir) { gem_dir }
      spec.extend(Ocran::GemSpecQueryable)
      yield spec, Pathname(gem_dir)
    end
  end

  # The gemspec lists files relative to the gem directory; returning them
  # relative made every --gem-spec build fail ("Don't know where to put
  # gemfile lib/demo.rb").
  def test_spec_files_are_absolute_paths_in_the_gem_directory
    with_gem do |spec, gem_dir|
      files = spec.find_gem_files([:spec], [])
      assert_equal [gem_dir / "data/table.txt", gem_dir / "lib/demo.rb"], files.sort
      assert files.all?(&:absolute?)
    end
  end

  def test_overlapping_file_sets_are_returned_once
    with_gem do |spec, gem_dir|
      loaded = [gem_dir / "lib/demo.rb"]
      files = spec.find_gem_files([:loaded, :scripts, :spec], loaded)
      assert_equal files.uniq, files
      assert_equal 1, files.count(gem_dir / "lib/demo.rb")
    end
  end

  # --verbose reported every loaded feature without a gemspec, i.e. every
  # standard library file: hundreds of lines that hid the real error. Only
  # a file in a gem directory without a loadable gemspec is worth a message.
  def test_detect_gems_from_reports_only_gem_directory_files
    stdlib = Pathname(RbConfig::CONFIG["rubylibdir"]) / "pp.rb"
    archdir = Pathname(RbConfig::CONFIG["archdir"]) / "etc.so"
    orphan = Pathname(Gem.path.first) / "gems" / "ocran-no-such-gem-0.0" / "lib" / "orphan.rb"

    out, _err = capture_io do
      assert_equal [], Ocran::GemSpecQueryable.detect_gems_from([stdlib, archdir, orphan], verbose: true)
    end
    assert_equal "Failed to load gemspec for #{orphan}\n", out
  end

  def test_find_spec_file_finds_abi_scoped_content_addressed_gemspec
    skip "Gem.ruby_abi is RubyGems 4.1+" unless Gem.respond_to?(:ruby_abi)

    Dir.mktmpdir do |raw_dir|
      dir = File.realpath(raw_dir)
      full_name = "demo-1.0-arm64-darwin-25-deadbeef"
      feature = File.join(dir, "gems", full_name, "lib", "demo.rb")
      abi_spec = File.join(dir, "specifications", Gem.ruby_abi, "#{full_name}.gemspec")
      FileUtils.mkdir_p(File.dirname(feature))
      FileUtils.mkdir_p(File.dirname(abi_spec))
      File.write(feature, "DEMO = 1\n")
      File.write(abi_spec, 'Gem::Specification.new { |s| s.name = "demo"; s.version = "1.0" }')

      saved_home = Gem.dir
      saved_path = Gem.path.dup
      Gem.use_paths(dir, [dir])
      begin
        assert_equal abi_spec, Ocran::GemSpecQueryable.find_spec_file(feature)
      ensure
        Gem.use_paths(saved_home, saved_path)
      end
    end
  end
end
