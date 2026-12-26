# frozen_string_literal: true
require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "../lib/ocran/option"
require_relative "../lib/ocran/config_file"

class TestConfigFile < Minitest::Test
  def setup
    @saved_dir = Dir.pwd
    @tmp = Dir.mktmpdir
    Dir.chdir(@tmp)
    File.write("app.rb", "puts 'hi'\n")
    File.write("extra.txt", "data")
    File.write("Gemfile", "")
  end

  def teardown
    Dir.chdir(@saved_dir)
    FileUtils.remove_entry(@tmp)
  end

  def test_parses_yaml_config_into_options
    File.write("ocran.yml", <<~YAML)
      # Build config
      script: app.rb
      files:
        - extra.txt
      output: dist/mytool
      gemfile: Gemfile
      gem_mode: all
      no_lzma: true
      chdir_exe_dir: true
      dry_run: true
      version_strings:
        CompanyName: "Example Corp"
        ProductName: 'My Tool'
      args:
        - --flag
        - value
    YAML

    opt = Ocran::Option.new
    opt.parse(["--config", "ocran.yml"])

    assert_equal File.expand_path("app.rb"), opt.script.to_s
    assert_equal 2, opt.source_files.size
    refute opt.enable_compression?
    assert opt.chdir_exe_dir?
    assert opt.dry_run?
    assert_equal({ "CompanyName" => "Example Corp", "ProductName" => "My Tool" }, opt.version_strings)
    assert_equal %w[--flag value], opt.argv
    assert_nil opt.prebuilt_stub
  end

  def test_cli_flags_override_config_file
    File.write("ocran.yml", <<~YAML)
      script: app.rb
      output: from_config
      no_lzma: true
    YAML

    opt = Ocran::Option.new
    opt.parse(["--config", "ocran.yml", "--output", "from_cli", "--lzma"])

    assert_match(/from_cli(\.exe)?\z/, opt.output_executable.to_s)
    assert opt.enable_compression?
  end

  def test_unknown_config_key_raises
    File.write("bad.yml", "not_a_real_key: true\n")
    error = assert_raises(RuntimeError) do
      Ocran::Option.new.parse(["--config", "bad.yml"])
    end
    assert_match(/unknown key "not_a_real_key"/, error.message)
  end

  def test_cli_overrides_mutually_exclusive_config_defaults
    File.write("ocran.yml", <<~YAML)
      script: app.rb
      output_dir: dist
      windows: true
      chdir_first: true
      quiet: true
    YAML

    opt = Ocran::Option.new
    opt.parse(["--config", "ocran.yml", "--output-zip", "dist.zip", "--console", "--chdir-exe-dir", "--verbose"])

    assert_nil opt.output_dir
    assert_equal File.expand_path("dist.zip"), opt.output_zip.to_s
    refute opt.force_windows?
    assert opt.force_console?
    refute opt.chdir_before?
    assert opt.chdir_exe_dir?
    refute opt.quiet?
    assert opt.verbose?
  end

  def test_cli_overrides_missing_scalar_file_defaults_including_aliases
    File.write("local.ico", "")
    File.write("local.manifest", "<assembly/>")
    File.write("ocran.yml", <<~YAML)
      script: app.rb
      icon: missing.ico
      application_manifest: missing.manifest
    YAML

    opt = Ocran::Option.new
    opt.parse(["--config", "ocran.yml", "--icon", "local.ico", "--manifest", "local.manifest"])

    assert_equal File.expand_path("local.ico"), opt.icon_filename.to_s
    assert_equal File.expand_path("local.manifest"), opt.application_manifest.to_s
  end

  def test_config_switch_as_option_value_is_not_misread
    opt = Ocran::Option.new
    opt.parse(["app.rb", "--set-version-string", "Comments", "--config"])
    assert_equal({ "Comments" => "--config" }, opt.version_strings)
  end

  def test_config_literal_double_dash_value_not_treated_as_separator
    File.write("ocran.yml", <<~YAML)
      script: app.rb
      version_strings:
        Comments: "--"
    YAML

    opt = Ocran::Option.new
    opt.parse(["--config", "ocran.yml"])
    assert_equal({ "Comments" => "--" }, opt.version_strings)
    assert_empty opt.argv
  end

  def test_dry_run_rejected_with_unsupported_modes
    Dir.mkdir("rt")
    Dir.mkdir("railsapp")
    Dir.mkdir("railsapp/config")
    File.write("railsapp/config/application.rb", "")

    [
      ["app.rb", "--dry-run", "--wasm=picoruby"],
      ["app.rb", "--dry-run", "--spinel"],
      ["railsapp", "--dry-run", "--roundhouse"],
      ["app.rb", "--dry-run", "--static-runtime", "rt"],
    ].each do |args|
      err = assert_raises(RuntimeError) { Ocran::Option.new.parse(args) }
      assert_match(/--dry-run cannot be used with/, err.message)
    end
  end
end
