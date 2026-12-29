# frozen_string_literal: true
require "minitest/autorun"
require "timeout"
require "tmpdir"
require_relative "../lib/ocran/stub_builder"

# Unit tests for Ocran::StubBuilder that need a built stub but do not run
# the packed executable.
class TestStubBuilder < Minitest::Test
  # An error while writing a compressed payload used to leave the LZMA
  # compressor waiting for more input, so the build hung instead of failing.
  def test_error_in_compressed_build_is_raised
    skip "no LZMA compressor available" unless Ocran::StubBuilder::LZMA_CMD
    skip "stub not built (run rake build)" unless File.exist?(Ocran::StubBuilder::STUB_PATH)

    Dir.mktmpdir do |dir|
      error = Timeout.timeout(60) do
        assert_raises(RuntimeError) do
          Ocran::StubBuilder.new(File.join(dir, "app"), enable_compression: true) do
            raise "payload failed"
          end
        end
      end
      assert_equal "payload failed", error.message
    end
  end

  # The executable is written to a temporary file next to the output and
  # renamed at the end; a failed build used to leave that file behind.
  def test_failed_build_leaves_no_temporary_file
    skip "stub not built (run rake build)" unless File.exist?(Ocran::StubBuilder::STUB_PATH)

    Dir.mktmpdir do |dir|
      assert_raises(RuntimeError) do
        Ocran::StubBuilder.new(File.join(dir, "app"), enable_compression: false) do
          raise "payload failed"
        end
      end
      assert_empty Dir.children(dir)
    end
  end

  # PE32+ (64-bit) stores IMAGE_DIRECTORY_ENTRY_SECURITY at OptionalHeader + 144,
  # whereas +128 is IMAGE_DIRECTORY_ENTRY_RESOURCE. Clearing an invalid security
  # entry must clear +144 and leave +128 intact.
  def test_clear_invalid_security_entry_handles_pe32_plus_without_touching_resources
    pe = 0x40
    opt = pe + 24
    bytes = "\0".b * 0x200
    bytes[0, 2] = "MZ"
    bytes[0x3c, 4] = [pe].pack("V")
    bytes[pe, 4] = "PE\0\0".b
    bytes[opt, 2] = [0x20b].pack("v") # PE32+
    bytes[opt + 108, 4] = [16].pack("V") # NumberOfRvaAndSizes
    # Resource directory (index 2 -> opt + 112 + 16 = opt + 128): RVA 0x4000 > file size
    bytes[opt + 128, 8] = [0x4000, 0x100].pack("VV")
    # Invalid security directory (index 4 -> opt + 112 + 32 = opt + 144): points past EOF
    bytes[opt + 144, 8] = [0x9000, 0x200].pack("VV")

    Dir.mktmpdir do |dir|
      path = File.join(dir, "stub.exe")
      File.binwrite(path, bytes)
      Ocran::StubBuilder.clear_invalid_security_entry(path)
      updated = File.binread(path)

      assert_equal [0x4000, 0x100], updated.byteslice(opt + 128, 8).unpack("VV"),
                   "resource directory at +128 must not be modified"
      assert_equal [0, 0], updated.byteslice(opt + 144, 8).unpack("VV"),
                   "invalid security directory at +144 must be cleared"
    end
  end
end
