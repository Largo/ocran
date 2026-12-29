# frozen_string_literal: true
require "fileutils"
require "tempfile"
require_relative "file_path_set"

module Ocran
  # Utility class that produces the actual executable. Opcodes
  # (create_file, mkdir etc) are added by invoking methods on an
  # instance of OcranBuilder.
  class StubBuilder
    Signature = [0x41, 0xb6, 0xba, 0x4e].freeze

    OP_CREATE_DIRECTORY = 1
    OP_CREATE_FILE = 2
    OP_SETENV = 3
    OP_SET_SCRIPT = 4
    OP_CREATE_SYMLINK = 5

    DEBUG_MODE          = 0x01
    EXTRACT_TO_EXE_DIR  = 0x02
    AUTO_CLEAN_INST_DIR = 0x04
    CHDIR_BEFORE_SCRIPT = 0x08
    DATA_COMPRESSED     = 0x10
    RUN_IN_EXE_DIR      = 0x20
    CHDIR_TO_EXE_DIR    = 0x40

    WINDOWS = Gem.win_platform?

    base_dir = File.expand_path("../../share/ocran", File.dirname(__FILE__))
    STUB_PATH = File.expand_path(WINDOWS ? "stub.exe" : "stub", base_dir)
    STUBW_PATH = WINDOWS ? File.expand_path("stubw.exe", base_dir) : nil
    LZMA_PATH = WINDOWS ? File.expand_path("lzma.exe", base_dir) : nil

    def self.find_posix_lzma_cmd
      if system("which lzma > /dev/null 2>&1")
        ["lzma", "--compress", "--stdout"]
      elsif system("which xz > /dev/null 2>&1")
        ["xz", "--format=lzma", "--compress", "--stdout"]
      elsif File.exist?("/opt/homebrew/bin/lzma")
        ["/opt/homebrew/bin/lzma", "--compress", "--stdout"]
      else
        nil
      end
    end

    LZMA_CMD = WINDOWS ? [LZMA_PATH, "e", "-si", "-so"] : find_posix_lzma_cmd

    attr_reader :data_size

    # Clear invalid security directory entries from PE executables
    # This is necessary because some linkers may set non-zero values in the
    # security directory even when there is no actual digital signature
    def self.clear_invalid_security_entry(file_path)
      data = File.binread(file_path)
      return unless data.bytesize >= 64 && data.byteslice(0, 2) == "MZ"

      # Read DOS header to find PE header offset
      pe_offset = data.byteslice(60, 4).unpack1("V")
      optional_offset = pe_offset + 24
      return if optional_offset + 2 > data.bytesize
      return unless data.byteslice(pe_offset, 4) == "PE\0\0"

      # PE32 (0x10b): DataDirectory at +96, NumberOfRvaAndSizes at +92
      # PE32+ (0x20b): DataDirectory at +112, NumberOfRvaAndSizes at +108
      data_dir_rel, dir_count_rel =
        case data.byteslice(optional_offset, 2).unpack1("v")
        when 0x10b then [96, 92]
        when 0x20b then [112, 108]
        else return
        end

      # IMAGE_DIRECTORY_ENTRY_SECURITY is index 4 (4 * 8 = 32 bytes into DataDirectory)
      security_entry_offset = optional_offset + data_dir_rel + 32
      return if security_entry_offset + 8 > data.bytesize

      dir_count = data.byteslice(optional_offset + dir_count_rel, 4).unpack1("V")
      return unless dir_count > 4

      # Read security directory entry (VirtualAddress/file offset and Size)
      sec_addr, sec_size = data.byteslice(security_entry_offset, 8).unpack("VV")

      # Check if security entry is invalid (points beyond file or overflows)
      if sec_size != 0 && (sec_addr == 0 || sec_addr >= data.bytesize || sec_size > data.bytesize - sec_addr)
        # Clear the invalid security entry
        data[security_entry_offset, 8] = "\x00" * 8
        File.binwrite(file_path, data)
      end
    end

    # chdir_before:
    # When set to true, the working directory is changed to the application's
    # deployment location at runtime.
    #
    # chdir_to_exe_dir:
    # When set to true, the working directory is changed to the directory
    # containing the (stub) executable before the script starts. This makes
    # relative file access resolve next to the executable regardless of how
    # it was invoked. Mutually exclusive with chdir_before.
    #
    # debug_mode:
    # When the debug_mode option is set to true, the stub will output debug information
    # when the exe file is executed. Debug mode can also be enabled within the directive
    # code using the enable_debug_mode method. This option is provided to transition to
    # debug mode from the initialization point of the stub.
    #
    # debug_extract:
    # When set to true, the runtime file is extracted to the directory where the executable resides,
    # and the extracted files remain even after the application exits.
    # When set to false, the runtime file is extracted to the system's temporary directory,
    # and the extracted files are deleted after the application exits.
    #
    # gui_mode:
    # When set to true, the stub does not display a console window at startup. Errors are shown in a dialog window.
    # When set to false, the stub reports errors through the console window.
    #
    # icon_path:
    # Specifies the path to the icon file to be embedded in the stub's resources.
    #
    # run_in_exe_dir:
    # When set to true, the stub runs the application directly from its own
    # directory instead of extracting to a temporary directory. Used for
    # installer (Inno Setup) wrapper executables where the application files
    # are installed next to the stub (pre-1.4/OCRA behavior). The directory
    # is never deleted on exit.
    #
    # stub_path:
    # Path to a stub binary to package with instead of the pre-built
    # stub shipped with the gem (e.g. an APE stub freshly compiled with
    # cosmocc, see --cosmo). When set, it takes precedence over both
    # STUB_PATH and STUBW_PATH.
    #
    def initialize(path, chdir_before: nil, chdir_to_exe_dir: nil,
                   debug_extract: nil, debug_mode: nil,
                   enable_compression: nil, gui_mode: nil, icon_path: nil,
                   run_in_exe_dir: nil, stub_path: nil,
                   version_strings: nil, file_version: nil, product_version: nil,
                   resource_strings: nil, execution_level: nil, application_manifest: nil)
      @dirs = FilePathSet.new
      @files = FilePathSet.new
      @data_size = 0

      if icon_path && !File.exist?(icon_path)
        raise "Icon file #{icon_path} not found"
      end

      output_dir = File.dirname(path)
      FileUtils.mkdir_p(output_dir) unless Dir.exist?(output_dir)
      stub_tmp = File.join(output_dir, ".ocran_stub_#{$$}_#{Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)}")
      stub_src = if stub_path
                   stub_path
                 elsif gui_mode && WINDOWS
                   STUBW_PATH
                 else
                   STUB_PATH
                 end
      begin
        IO.copy_stream(stub_src, stub_tmp)
        stub = stub_tmp

        # Clear any invalid security directory entries from the stub (Windows only)
        self.class.clear_invalid_security_entry(stub) if WINDOWS

        # Embed icon resource (Windows only)
        if icon_path && WINDOWS
          require_relative "ed_icon"
          EdIcon.update_icon(stub, icon_path.to_s)
        end

        # Embed rcedit-style PE resources: version info, manifest, string table
        # (Windows only). This must run before the opcode data is appended below,
        # because BeginUpdateResource/EndUpdateResource rewrites the whole PE file.
        # Only loaded when asked for, like ed_icon: it requires fiddle, which
        # since Ruby 4.0 is a bundled gem that the application's own bundle
        # (ocran run under its `bundle exec`) need not include.
        resource_options = [version_strings, file_version, product_version,
                            resource_strings, execution_level, application_manifest]
        if WINDOWS && resource_options.any? { |v| v && !(v.respond_to?(:empty?) && v.empty?) }
          manifest_xml = application_manifest ? File.read(application_manifest, encoding: "UTF-8") : nil
          require_relative "ed_resource"
          EdResource.update(stub,
                            version_strings: version_strings,
                            file_version: file_version,
                            product_version: product_version,
                            resource_strings: resource_strings,
                            manifest_xml: manifest_xml,
                            execution_level: execution_level)
        end

        File.open(stub, "ab") do |of|
          @of = of
          @opcode_offset = @of.size

          actually_compressed = !!(enable_compression && LZMA_CMD)
          if enable_compression && !LZMA_CMD
            STDERR.puts "WARNING: No LZMA compressor (lzma/xz) found; building uncompressed executable."
          end

          write_header(debug_mode, debug_extract, chdir_before, actually_compressed, run_in_exe_dir, chdir_to_exe_dir)

          b = proc {
            yield(self)
          }

          if actually_compressed
            compress(&b)
          else
            b.yield
          end

          write_footer
        end

        File.rename(stub, path)
      rescue Exception
        # The half-written executable sits next to the requested output,
        # under a name nobody would look for; do not leave it behind.
        FileUtils.rm_f(stub_tmp)
        raise
      end
      File.chmod(0755, path) unless WINDOWS
    end

    def mkdir(target)
      return unless @dirs.add?("/", target)

      write_opcode(OP_CREATE_DIRECTORY)
      write_path(target)
    end

    def symlink(link_path, target)
      write_opcode(OP_CREATE_SYMLINK)
      write_path(link_path)
      write_string(target.to_s)
    end

    def cp(source, target)
      unless File.exist?(source)
        raise "The file does not exist (#{source})"
      end

      return unless @files.add?(source, target)

      write_opcode(OP_CREATE_FILE)
      write_path(target)
      write_file(source)
    end

    # Specifies the final application script to be launched, which can be called
    # from any position in the data stream. It cannot be specified more than once.
    #
    # You can omit setting OP_SET_SCRIPT without issues, in which case
    # the stub terminates without launching anything after performing other
    # runtime operations.
    def exec(image, script, *argv)
      if @script_set
        raise "Script is already set"
      end
      @script_set = true

      write_opcode(OP_SET_SCRIPT)
      write_string_array(convert_to_native(image), convert_to_native(script), *argv)
    end

    def export(name, value)
      write_opcode(OP_SETENV)
      write_string(name.to_s)
      write_string(value.to_s)
    end

    def compress
      raise "No LZMA compressor found" unless LZMA_CMD

      IO.popen(LZMA_CMD, "r+b") do |lzma|
        _of, @of = @of, lzma
        writer = Thread.new do
          # An error is re-raised in the main thread by writer.value below.
          Thread.current.report_on_exception = false
          yield(self)
        ensure
          # Always end the compressor's input, also when the block raised:
          # otherwise copy_stream below waits for more output forever.
          begin
            lzma.close_write
          rescue IOError, SystemCallError
            # The pipe is already closed or broken; the compressor has
            # nothing more to read either way.
          end
        end
        IO.copy_stream(lzma, _of)
        writer.value
      ensure
        @of = _of
      end

      unless $?.success?
        raise "LZMA compressor failed (exit status #{$?.exitstatus.inspect})"
      end

      # Calculate the position to write the LZMA decompressed size (64-bit unsigned integer)
      # @opcode_offset: start position of the data section
      # 1: size of the header byte
      # 5: size of the LZMA header in bytes
      File.binwrite(@of.path, [@data_size].pack("Q<"), @opcode_offset + 1 + 5)
    end
    private :compress

    def write_header(debug_mode, debug_extract, chdir_before, compressed, run_in_exe_dir = nil, chdir_to_exe_dir = nil)
      next_to_exe, delete_after = debug_extract, !debug_extract
      if run_in_exe_dir
        # Wrapper mode: run in place next to the executable — never extract,
        # and (critically) never delete the application directory on exit.
        next_to_exe, delete_after = false, false
      end
      @of << [0 |
                (debug_mode ? DEBUG_MODE : 0) |
                (next_to_exe ? EXTRACT_TO_EXE_DIR : 0) |
                (delete_after ? AUTO_CLEAN_INST_DIR : 0) |
                (chdir_before ? CHDIR_BEFORE_SCRIPT : 0) |
                (compressed ? DATA_COMPRESSED : 0) |
                (run_in_exe_dir ? RUN_IN_EXE_DIR : 0) |
                (chdir_to_exe_dir ? CHDIR_TO_EXE_DIR : 0)
      ].pack("C")
    end
    private :write_header

    def write_opcode(op)
      @of << [op].pack("C")
      @data_size += 1
    end
    private :write_opcode

    def write_size(i)
      if i > 0xFFFF_FFFF
        raise ArgumentError, "Size #{i} is too large: must be 32-bit unsigned integer (0 to 4294967295)"
      end

      @of << [i].pack("V")
      @data_size += 4
    end
    private :write_size

    def write_string(str)
      len = str.bytesize + 1 # +1 to account for the null terminator

      if len > 0xFFFF
        raise ArgumentError, "String length #{len} is too large: must be less than or equal to 65535 bytes including null terminator"
      end

      write_size(len)
      @of << [str].pack("Z*")
      @data_size += len
    end
    private :write_string

    def write_string_array(*str_array)
      ary = str_array.map(&:to_s)

      if ary.any?(&:empty?)
         raise ArgumentError, "Argument list must not contain empty strings"
      end

      # Append an empty string so that when joined with "\0", the final buffer
      # ends in two consecutive NUL bytes (double–NUL terminator) to mark end-of-list.
      ary << ""

      size = ary.sum(0) { |s| s.bytesize + 1 }
      write_size(size)
      ary.each_slice(1) { |a| @of << a.pack("Z*") }
      @data_size += size
    end
    private :write_string_array

    def write_file(src)
      size = File.size(src)
      write_size(size)
      IO.copy_stream(src, @of)
      @data_size += size
    end
    private :write_file

    def write_path(path)
      write_string(convert_to_native(path))
    end
    private :write_path

    def write_footer
      @of << ([@opcode_offset] + Signature).pack("VC*")
    end
    private :write_footer

    def convert_to_native(path)
      WINDOWS ? path.to_s.tr(File::SEPARATOR, "\\") : path.to_s
    end
    private :convert_to_native
  end
end
