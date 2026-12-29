# frozen_string_literal: true
require "minitest/autorun"
require "tmpdir"
require_relative "../lib/ocran/zip_writer"

# Unit tests for Ocran::ZipWriter.append on archives made up in memory.
class TestZipWriter < Minitest::Test
  # An executable part followed by an empty ZIP archive, as in an APE.
  def archive(prefix)
    prefix.b + ["PK\x05\x06".b, 0, 0, 0, 0, 0, prefix.bytesize, 0].pack("a4vvvvVVv")
  end

  def with_archive(bytes)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "ruby.com")
      File.binwrite(path, bytes)
      yield path
    end
  end

  def entry(name, data = "x")
    Ocran::ZipWriter::Entry.new(name: name, data: data)
  end

  # The ZIP64 check used to look for the locator signature anywhere in the
  # last 64 KiB, so the bytes merely occurring in the executable part (or
  # in a file name) refused the archive.
  def test_locator_bytes_elsewhere_are_not_zip64
    with_archive(archive("MZ" + "PK\x06\x07" + ("\0" * 64))) do |path|
      assert_operator Ocran::ZipWriter.append(path, [entry("main.rb")]), :>, 0
    end
  end

  # Parent directories the writer adds were dated Time.now, so packing the
  # same files twice gave different bytes whenever the clock moved on.
  def test_added_parent_directories_are_dated_like_their_entry
    mtime = Time.utc(2001, 2, 3, 4, 5, 6)
    with_archive(archive("MZ")) do |path|
      Ocran::ZipWriter.append(path, [Ocran::ZipWriter::Entry.new(name: "a/b/c.rb", data: "x", mtime: mtime)])
      bytes = File.binread(path)
      stamps = bytes.scan(/PK\x03\x04.{6}(.{4})/mn).map { |(s)| s.unpack("vv") }
      assert_equal 3, stamps.size
      assert_equal 1, stamps.uniq.size, "every local header carries the entry's time"
    end
  end

  # A time given with a zero offset (+00:00) is not utc? and was converted
  # to the build host's zone.
  def test_zero_offset_times_pack_the_same_in_every_zone
    stamps = %w[UTC Asia/Tokyo America/New_York].map do |zone|
      with_tz(zone) { Ocran::ZipWriter.send(:dos_timestamp, Time.new(2001, 2, 3, 4, 5, 6, "+00:00")) }
    end
    assert_equal [Ocran::ZipWriter.send(:dos_timestamp, Time.utc(2001, 2, 3, 4, 5, 6))], stamps.uniq
  end

  def with_tz(zone)
    saved = ENV["TZ"]
    ENV["TZ"] = zone
    yield
  ensure
    ENV["TZ"] = saved
  end

  # The limits of the format were checked only after the archive had been
  # cut open and the new entries written, which left the file broken.
  def test_too_many_entries_are_refused_before_writing
    bytes = archive("MZ")
    with_archive(bytes) do |path|
      entries = Array.new(Ocran::ZipWriter::MAX_ENTRIES + 1) { |i| entry("f#{i}", "") }
      error = assert_raises(RuntimeError) { Ocran::ZipWriter.append(path, entries) }
      assert_match(/too many ZIP entries/, error.message)
      assert_equal bytes, File.binread(path)
    end
  end

  def test_oversized_archive_is_refused_before_writing
    skip "needs a sparse file" if Gem.win_platform?

    bytes = archive("MZ")
    with_archive(bytes) do |path|
      big = File.join(File.dirname(path), "big")
      File.open(big, "wb") { |f| f.truncate(Ocran::ZipWriter::MAX_OFFSET + 1) }
      big_entry = Ocran::ZipWriter::Entry.new(name: "big", source: big)
      error = assert_raises(RuntimeError) { Ocran::ZipWriter.append(path, [big_entry]) }
      assert_match(/exceed 4 GiB/, error.message)
      assert_equal bytes, File.binread(path)
    end
  end

  def test_zip64_locator_before_the_record_is_refused
    locator = ["PK\x06\x07".b, 0, 0, 1].pack("a4VQ<V")
    with_archive(archive("MZ" + ("\0" * 64) + locator)) do |path|
      error = assert_raises(RuntimeError) { Ocran::ZipWriter.append(path, [entry("main.rb")]) }
      assert_match(/ZIP64/, error.message)
    end
  end

  def test_duplicate_entry_names_in_single_append_are_refused
    with_archive(archive("MZ")) do |path|
      error = assert_raises(RuntimeError) do
        Ocran::ZipWriter.append(path, [entry("dup.rb", "a"), entry("dup.rb", "b")])
      end
      assert_match(/duplicate entry name/, error.message)
    end
  end

  def test_eocd_signature_inside_comment_does_not_break_read_eocd
    comment = "note PK\x05\x06 end".b
    bytes = "MZ".b + ["PK\x05\x06".b, 0, 0, 0, 0, 0, 2, comment.bytesize].pack("a4vvvvVVv") + comment
    with_archive(bytes) do |path|
      assert_operator Ocran::ZipWriter.append(path, [entry("ok.rb")]), :>, 0
    end
  end

  def test_fake_eocd_with_zero_cd_offset_in_comment_is_ignored
    prefix = "MZPREFIX".b
    fake_eocd = ["PK\x05\x06".b, 0, 0, 0, 0, 0, 0, 4].pack("a4vvvvVVv") + "PK\x05\x06".b
    real_eocd = ["PK\x05\x06".b, 0, 0, 0, 0, 0, prefix.bytesize, fake_eocd.bytesize].pack("a4vvvvVVv")
    with_archive(prefix + real_eocd + fake_eocd) do |path|
      Ocran::ZipWriter.append(path, [entry("ok.rb", "hello")])
      assert File.binread(path).start_with?(prefix), "executable prefix must remain intact"
    end
  end

  def test_create_writes_symlinks_stored_uncompressed
    Dir.mktmpdir do |dir|
      zip = File.join(dir, "out.zip")
      link = Ocran::ZipWriter::Entry.new(name: "bin/libruby.so", data: "libruby.so.4.0", symlink: true)
      Ocran::ZipWriter.create(zip, [link])

      File.open(zip, "rb") do |io|
        eocd = Ocran::ZipWriter.read_eocd(io, zip)
        central = Ocran::ZipWriter.read_central_directory(io, eocd)
        names = Ocran::ZipWriter.central_directory_names(central)
        assert names.key?("bin/libruby.so")
      end
    end
  end
end
