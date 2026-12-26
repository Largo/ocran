# frozen_string_literal: true
require "minitest/autorun"
require "tmpdir"
require_relative "../lib/ocran/dry_run_builder"

class TestDryRunBuilder < Minitest::Test
  def test_records_files_and_formats_size_breakdown
    Dir.mktmpdir do |dir|
      app = File.join(dir, "app.rb")
      gem_rb = File.join(dir, "foo.rb")
      ext_gem_rb = File.join(dir, "bar.rb")
      ruby_bin = File.join(dir, "ruby")
      libssl = File.join(dir, "libssl.so.3")
      File.write(app, "a" * 512)
      File.write(gem_rb, "b" * 2048)
      File.write(ext_gem_rb, "d" * 1024)
      File.write(ruby_bin, "c" * 4096)
      File.write(libssl, "e" * 3072)

      builder = Ocran::DryRunBuilder.new do |b|
        b.mkdir("src")
        b.cp(app, "src/app.rb")
        b.cp(gem_rb, "lib/ruby/gems/4.0.0/gems/foo-1.0.0/lib/foo.rb")
        b.cp(ext_gem_rb, "gems/gems/bar-2.0.0/lib/bar.rb")
        b.cp(ruby_bin, "bin/ruby")
        b.cp(libssl, "bin/libssl.so.3")
        b.symlink("bin/libruby.so", "libruby.so.4.0")
        b.export("GEM_HOME", "<ROOT>/lib/ruby/gems/4.0.0")
        b.exec("bin/ruby", "src/app.rb")
      end

      summary = builder.summary
      assert_equal 5, summary[:total_files]
      assert_equal 1, summary[:total_dirs]
      assert_equal 1, summary[:total_symlinks]
      assert_equal 512 + 2048 + 1024 + 4096 + 3072, summary[:total_bytes]
      assert_equal 512, summary[:categories][:app_files][:bytes]
      assert_equal 2048 + 1024, summary[:categories][:gems][:bytes]
      assert_equal 4096, summary[:categories][:ruby_runtime][:bytes]
      assert_equal 3072, summary[:categories][:native_libs][:bytes]

      report = builder.format_report
      assert_includes report, "Dry-run summary"
      assert_includes report, "foo-1.0.0"
      assert_includes report, "bar-2.0.0"
      assert_includes report, "native_libs"
      assert_includes report, "ruby_runtime"
    end
  end
end
