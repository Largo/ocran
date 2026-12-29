# frozen_string_literal: true
require "minitest/autorun"
require "fileutils"
require "tmpdir"
require_relative "../lib/ocran/inno_setup_script_builder"

# Unit tests for the [Dirs]/[Files] sections Ocran::InnoSetupScriptBuilder
# appends to the user's Inno Setup script. Compiling them needs ISCC; the
# text is checked everywhere.
class TestInnoSetupScriptBuilder < Minitest::Test
  def build_script
    Dir.mktmpdir do |dir|
      # The builder writes its script to the working directory, like ISCC.
      Dir.chdir(dir) do
        source = File.join(dir, "a{b}.rb")
        File.write(source, "")
        plain = File.join(dir, "plain.rb")
        File.write(plain, "")
        builder = Ocran::InnoSetupScriptBuilder.new(nil)
        yield builder, source, plain
        lines = File.read(builder.build).lines(chomp: true)
        # The builder's Tempfile is in dir. Remove it now: left to its
        # finalizer, it may vanish while mktmpdir is deleting the directory,
        # which then fails with ENOENT (seen on Windows).
        File.unlink(builder.path)
        lines
      end
    end
  end

  # "{" starts an Inno Setup constant in Name, DestDir and DestName; a
  # packed path containing one ("lib/{x}") broke the installer build.
  def test_braces_in_destinations_are_escaped
    source = nil
    lines = build_script do |builder, src, plain|
      source = src
      builder.mkdir("data/{y}")
      builder.cp(src, "lib/{x}/a{b}.rb")
      builder.cp(plain, "lib/plain.rb")
    end

    assert_includes lines, 'Name: "{app}/data/{{y}";'
    assert_includes lines, %(Source: "#{source}"; DestDir: "{app}/lib/{{x}"; DestName: "a{{b}.rb";)
    assert(lines.any? { |line| line.end_with?('plain.rb"; DestDir: "{app}/lib";') })
  end

  # 32-bit ISCC.exe is subject to Windows WOW64 redirection when opening
  # System32 paths (causing VCRUNTIME140_1.dll to fail as missing and
  # VCRUNTIME140.dll to be read from SysWOW64). Files under System32 must be
  # staged outside it with DestName preserving the original filename.
  def test_system32_files_are_staged_outside_system32
    Dir.mktmpdir do |dir|
      fake_sys32 = File.join(dir, "Windows", "System32")
      FileUtils.mkdir_p(fake_sys32)
      dll = File.join(fake_sys32, "VCRUNTIME140_1.dll")
      File.binwrite(dll, "MZ64-BIT-RUNTIME")

      other = File.join(dir, "app.rb")
      File.write(other, "puts 1\n")

      staged_path = nil
      Dir.chdir(dir) do
        builder = Ocran::InnoSetupScriptBuilder.new(nil, system32_dir: fake_sys32)
        begin
          builder.cp(dll, "bin/VCRUNTIME140_1.dll")
          # Repeated add of the same System32 source reuses the staged file.
          builder.cp(dll, "bin/VCRUNTIME140_1.dll")
          builder.cp(other, "src/app.rb")

          lines = File.read(builder.build).lines(chomp: true)
          File.unlink(builder.path)

          dll_line = lines.find { |l| l.include?('DestName: "VCRUNTIME140_1.dll";') }
          assert dll_line, "expected staged VCRUNTIME140_1.dll entry in:\n#{lines.join("\n")}"
          staged_path = dll_line[/Source: "([^"]+)"/, 1]
          refute_equal dll, staged_path
          assert_equal "MZ64-BIT-RUNTIME", File.binread(staged_path)
          assert_includes dll_line, 'DestDir: "{app}/bin";'

          assert_includes lines, %(Source: "#{other}"; DestDir: "{app}/src";)
        ensure
          builder.cleanup
        end
      end

      refute File.exist?(staged_path), "cleanup should remove staged System32 file"
    end
  end
end
