# frozen_string_literal: true
require "minitest/autorun"
require "fileutils"
require "open3"
require "pathname"
require "rbconfig"
require "tmpdir"
require "bundler"
require_relative "../lib/ocran/compatibility_scan"
require_relative "../lib/ocran/spinel_compatibility"
require_relative "../lib/ocran/direction"
require_relative "../lib/ocran/runtime_environment"
require_relative "../lib/ocran/option"

# Tests for Ruby 4 / 4.1 packaging support:
# - rubygems/path_support.rb packed for clean-room execution (Ruby 4.1 lazy autoloads)
# - Built-in ::Ruby::Prism preference in CompatibilityScan & SpinelCompatibility
# - Ruby::Box (RUBY_BOX=1) dependency tracing and runtime env export
class TestRuby4Packaging < Minitest::Test
  OcranRoot = File.expand_path("..", __dir__)
  OcranExe = File.join(OcranRoot, "exe", "ocran")

  def setup
    @tmp = File.realpath(Dir.mktmpdir(".ocrantest-ruby4-"))
  end

  def teardown
    FileUtils.rm_rf(@tmp)
  end

  def run_ocran(dir, *args, env: {})
    Bundler.with_original_env do
      Open3.capture2e(env, RbConfig.ruby, "-I#{File.join(OcranRoot, "lib")}", OcranExe, *args, chdir: dir)
    end
  end

  def test_normalized_features_includes_rubygems_path_support
    rubygems_rb = $LOADED_FEATURES.find { |f| f.tr("\\", "/").end_with?("/rubygems.rb") }
    skip "rubygems.rb not in $LOADED_FEATURES" unless rubygems_rb

    fake_env = Struct.new(:loaded_features, :load_path, :pwd, :env, :loaded_specs) do
      def expand_path(p) = File.expand_path(p, pwd)
      def find_load_path(_p) = nil
      def bundler_setup_loaded? = false
      def activated_gems = []
    end.new([rubygems_rb], [], @tmp, {}, [])

    script = File.join(@tmp, "app.rb")
    File.write(script, "puts :ok\n")
    option = Ocran::Option.new
    option.parse([script])

    direction = Ocran::Direction.new(fake_env, fake_env, option)
    features = direction.normalized_features.map { |p| p.to_s.tr("\\", "/") }
    assert features.any? { |f| f.end_with?("/rubygems/core_ext/kernel_require.rb") },
           "expected kernel_require.rb in normalized_features: #{features.inspect}"
    assert features.any? { |f| f.end_with?("/rubygems/path_support.rb") },
           "expected path_support.rb in normalized_features: #{features.inspect}"
  end

  def test_compatibility_scan_prefers_builtin_ruby_prism_and_parses_ruby41_syntax
    skip "built-in ::Ruby::Prism is Ruby 4.1+" unless defined?(::Ruby::Prism)

    assert_equal ::Ruby::Prism, Ocran::CompatibilityScan.prism_module

    script = File.join(@tmp, "ruby41_syntax.rb")
    File.write(script, <<~RUBY)
      def ignore_block(a, b, &nil)
        a + b
      end
      puts ignore_block(1, 2)
    RUBY

    analysis = nil
    _out, err = capture_io do
      analysis = Ocran::SpinelCompatibility.new(script).analyze
    end
    assert analysis.scanned?, "expected CompatibilityScan to scan with ::Ruby::Prism"
    assert analysis.errors.empty?, analysis.report
    refute_match(/prism was loaded from the standard library/, err)
  end

  # Ruby 4.1 made ErrorHighlight, DidYouMean and SyntaxSuggest lazy C-level
  # autoloads, so a script that activates no gems during the dependency run
  # leaves rubygems/path_support.rb out of $LOADED_FEATURES. Without packing
  # it explicitly, any rescued LoadError in Kernel#require triggers
  # Gem.try_activate -> Gem::PathSupport and crashes with NameError when no
  # host Ruby is reachable.
  def test_clean_room_packaged_app_survives_gem_paths_and_rescued_load_error
    script = File.join(@tmp, "minimal_gem_probe.rb")
    File.write(script, <<~RUBY)
      # During OCRAN's dependency run (OCRAN_EXECUTABLE unset), exit before
      # calling Gem.path or require so rubygems/path_support.rb is NOT loaded
      # into $LOADED_FEATURES on Ruby 4.1.
      if ENV["OCRAN_PROBE_RUNTIME"] == "1"
        paths = Gem.path
        rescued = begin
          require "ocran_definitely_missing_optional_lib_41"
          "unexpected"
        rescue LoadError
          "load_error_rescued"
        end
        puts "OK:\#{paths.is_a?(Array)}:\#{rescued}"
      end
    RUBY

    out_dir = File.join(@tmp, "out")
    build_out, status = run_ocran(@tmp, script, "--output-dir", out_dir, "--no-wrapper-exe")
    assert status.success?, "build failed:\n#{build_out}"

    # Verify rubygems/path_support.rb was actually packed into the output tree.
    packed_path_support = Dir.glob(File.join(out_dir, "lib", "ruby", "**", "rubygems", "path_support.rb"))
    refute_empty packed_path_support, "rubygems/path_support.rb was not packed into #{out_dir}"

    launcher = Gem.win_platform? ? File.join(out_dir, "minimal_gem_probe.bat") : File.join(out_dir, "minimal_gem_probe.sh")
    assert File.file?(launcher), "launcher missing: #{launcher}"

    run_out, run_status =
      if Gem.win_platform?
        Bundler.with_original_env do
          Open3.capture2e(
            { "PATH" => "C:\\Windows\\system32;C:\\Windows", "OCRAN_PROBE_RUNTIME" => "1" },
            "cmd", "/c", File.basename(launcher),
            chdir: out_dir
          )
        end
      else
        Open3.capture2e(
          "env", "-i", "PATH=/usr/bin:/bin", "HOME=#{@tmp}", "OCRAN_PROBE_RUNTIME=1", launcher
        )
      end
    assert run_status.success?, "clean-room run failed:\n#{run_out}"
    assert_includes run_out, "OK:true:load_error_rescued"
  end

  def test_ruby_box_dependencies_and_env_exported_end_to_end
    skip "Ruby::Box is Ruby 4.0+" unless defined?(::Ruby::Box)

    FileUtils.mkdir_p(File.join(@tmp, "box_app", "lib"))
    File.write(File.join(@tmp, "box_app", "lib", "boxed_lazy.rb"), <<~RUBY)
      module BoxedHelper
        Lazy = "FROM_LAZY"
      end
    RUBY
    File.write(File.join(@tmp, "box_app", "lib", "boxed_helper.rb"), <<~RUBY)
      module BoxedHelper
        autoload :Lazy, File.expand_path("boxed_lazy", __dir__)
        def self.value = "FROM_BOX"
      end
    RUBY
    script = File.join(@tmp, "box_app", "main.rb")
    # Require a pure-Ruby bundled gem (base64) and a local file inside the box
    # only. Pure-Ruby avoids RubyInstaller's Windows SxS error 14001 when
    # Ruby::Box copies a C extension (.so) into a temp dir without its sibling
    # .so-assembly.manifest.
    File.write(script, <<~'RUBY')
      raise "Ruby::Box not enabled" unless Ruby::Box.enabled?
      helper = File.expand_path("lib/boxed_helper", __dir__)
      $box = Ruby::Box.new
      $box.eval("require 'base64'; require #{helper.inspect}")
      encoded = $box.eval('Base64.strict_encode64("box")')
      val = $box.eval("BoxedHelper.value")
      lazy = ENV["OCRAN_BOX_RUNTIME"] == "1" ? $box.eval("BoxedHelper::Lazy") : "SKIP"
      puts "BOX_OK:#{Ruby::Box.enabled?}:#{encoded}:#{val}:#{lazy}"
    RUBY

    out_dir = File.join(@tmp, "box_out")
    build_out, status = run_ocran(
      File.join(@tmp, "box_app"),
      script,
      "--output-dir", out_dir,
      "--no-wrapper-exe",
      env: { "RUBY_BOX" => "1" }
    )
    assert status.success?, "RUBY_BOX build failed:\n#{build_out}"
    refute_match(/Attempting to trigger autoload of Gem::SpecFetcher/, build_out)
    assert_match(/Attempting to trigger autoload of BoxedHelper::Lazy/, build_out)

    launcher = Gem.win_platform? ? File.join(out_dir, "main.bat") : File.join(out_dir, "main.sh")
    assert File.file?(launcher), "launcher missing: #{launcher}"
    assert_match(/RUBY_BOX/, File.read(launcher), "launcher did not export RUBY_BOX=1")

    # Launch WITHOUT RUBY_BOX in caller's environment: the packaged app must
    # enable Ruby::Box itself and resolve base64, lib/boxed_helper.rb, and the
    # autoloaded lib/boxed_lazy.rb.
    run_out, run_status =
      if Gem.win_platform?
        Bundler.with_original_env do
          Open3.capture2e(
            { "PATH" => "C:\\Windows\\system32;C:\\Windows", "RUBY_BOX" => nil, "OCRAN_BOX_RUNTIME" => "1" },
            "cmd", "/c", File.basename(launcher),
            chdir: out_dir
          )
        end
      else
        Open3.capture2e("env", "-i", "PATH=/usr/bin:/bin", "HOME=#{@tmp}", "OCRAN_BOX_RUNTIME=1", launcher)
      end
    assert run_status.success?, "packaged Ruby::Box app failed:\n#{run_out}"
    assert_includes run_out, "BOX_OK:true:Ym94:FROM_BOX:FROM_LAZY"
  end
end
