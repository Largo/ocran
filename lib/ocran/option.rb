# frozen_string_literal: true
require "pathname"

module Ocran
  class Option
    load File.expand_path("refine_pathname.rb", __dir__) unless defined? RefinePathname
    using RefinePathname

    # Valid values for --set-requested-execution-level (manifest UAC levels).
    EXECUTION_LEVELS = %w[asInvoker highestAvailable requireAdministrator].freeze

    def initialize
      @options = {
        :add_all_core? => false,
        :add_all_encoding? => true,
        :application_manifest => nil,
        :argv => [],
        :auto_detect_dlls? => true,
        :bundle_identifier => nil,
        :macosx_bundle => nil,
        :macosx_bundle? => false,
        :runtime_dlls => [],
        :static_runtime => nil,
        :chdir_before? => false,
        :chdir_exe_dir? => false,
        :cosmo_cc => nil,
        :cosmo_ruby => nil,
        :cosmo_zip? => false,
        :dry_run? => false,
        :enable_compression? => true,
        :enable_debug_extract? => false,
        :enable_debug_mode? => false,
        :execution_level => nil,
        :extra_dlls => [],
        :file_version => nil,
        :force_console? => false,
        :force_windows? => false,
        :gem_options => [],
        :gemfile => nil,
        :icon_filename => nil,
        :inputs => [],
        :inno_setup_script => nil,
        :load_autoload? => true,
        :output_dir => nil,
        :output_override => nil,
        :output_zip => nil,
        :product_version => nil,
        :quiet? => false,
        :resource_strings => {},
        :roundhouse? => false,
        :roundhouse_app => nil,
        :roundhouse_options => [],
        :roundhouse_output => nil,
        :rubyopt => nil,
        :run_script? => true,
        :script => nil,
        :source_files => [],
        :spinel? => false,
        :spinel_options => [],
        :verbose? => false,
        :version_strings => {},
        :warning? => true,
        :wasm_options => [],
        :wasm_output => nil,
        :wasm_ruby => nil,
        :wasm_runtime => nil,
        :wasm_zip? => false,
        :wrapper_exe? => true,
      }
      @warnings = []
    end

    def usage
      <<EOF
ocran [options] script.rb

Ocran options:

--help, -h         Display this information.
--quiet            Suppress output while building executable.
--verbose          Show extra output while building executable.
--version          Display version number and exit.
--config <file>    Load options from a YAML configuration file (CLI flags override).
--dry-run          Run dependency detection and print a size breakdown without writing output.

Packaging options:

--dll dllname      Include additional DLLs from the Ruby bindir.
--add-all-core     Add all core ruby libraries to the executable.
--gemfile <file>   Add all gems and dependencies listed in a Bundler Gemfile.
--no-enc           Exclude encoding support files

Gem content detection modes:

--gem-minimal[=gem1,..]  Include only loaded scripts
--gem-guess=[gem1,...]   Include loaded scripts & best guess (DEFAULT)
--gem-all[=gem1,..]      Include all scripts & files
--gem-full[=gem1,..]     Include EVERYTHING
--gem-spec[=gem1,..]     Include the files listed in the gemspec

  minimal: loaded scripts
  guess: loaded scripts and other files
  all: loaded scripts, other scripts, other files (except extras)
  full: Everything found in the gem directory

--[no-]gem-scripts[=..]  Other script files than those loaded
--[no-]gem-files[=..]    Other files (e.g. data files)
--[no-]gem-extras[=..]   Extra files (README, etc.)

  scripts: .rb/.rbw files
  extras: C/C++ sources, object files, test, spec, README
  files: all other files

Auto-detection options:

--no-dep-run       Don't run script.rb to check for dependencies (usually
                   needs --add-all-core, and --gem-full with --gemfile).
--no-autoload      Don't load/include script.rb's autoloads.
--no-autodll       Disable detection of runtime DLL dependencies.

Output options:

--output <file>    Name the exe to generate. Defaults to ./<scriptname>.exe.
--output-dir <dir> Output all files to a directory with a launch script instead of an exe.
--output-zip <file> Output a zip archive containing all files and a launch script.
--no-wrapper-exe   Do not add the wrapper executable to installer, directory or
                   zip output (a launch script is always included there).
--macosx-bundle    Build a macOS .app bundle. Use --output to name it (default: <scriptname>.app).
--bundle-id <id>   Bundle identifier for the macOS app bundle (default: com.example.<appname>).
--no-lzma          Disable LZMA compression of the executable.
--innosetup <file> Use given Inno Setup script (.iss) to create an installer.

Executable options:

--windows          Force Windows application (rubyw.exe)
--console          Force console application (ruby.exe)
--chdir-first      When exe starts, change working directory to app dir.
--chdir-exe-dir    When exe starts, change working directory to the directory
                   containing the executable itself.
--icon <ico>       Replace icon with a custom one.
--rubyopt <str>    Set the RUBYOPT environment variable when running the executable.
                   -I/-r entries with absolute build-machine paths are
                   translated to their packed locations at build time.
--debug            Executable will be verbose.
--debug-extract    Executable will unpack to local dir and not delete after.

PE resource options (Windows, rcedit-compatible):

--set-version-string <key> <value>  Add a StringFileInfo entry (e.g. CompanyName).
                                     Alias: --version-string
--set-file-version <x.y.z.w>         Set the file version. Alias: --file-version
--set-product-version <x.y.z.w>      Set the product version. Alias: --product-version
--set-resource-string <id> <value>   Set an RT_STRING table entry by numeric id.
                                     Alias: --resource-string
--set-requested-execution-level <level>  Set the manifest UAC level (asInvoker,
                                     highestAvailable, requireAdministrator).
                                     Alias: --uac-level
--application-manifest <file>        Embed the given file as the application manifest.
                                     Alias: --manifest

Experimental options:

--static-runtime <runtime-dir>  Build a single executable that runs the
                   application without extracting anything: a statically
                   linked Ruby (the static runtime in <runtime-dir>, built
                   with the scripts in runtime/) with the application as a
                   ZIP archive. The runtime decides the target: Windows or
                   Linux (archive appended, readable with unzip or 7-Zip)
                   or macOS (archive linked in as section __OCRAN,__zip;
                   packaging needs a Mac). The runtime's own standard
                   library and bundled gems are packed; C extensions must
                   be linked into the runtime. The build host's Ruby must
                   have the runtime's API version (e.g. 4.0.0).
--runtime-dll <lib,...>  With --static-runtime: link these C libraries of the
                   runtime's SDK as DLLs shipped next to the executable
                   instead of into it (e.g. iconv,sybdb - the LGPL ones;
                   see runtime/LICENSES.md). Their DLL dependencies come
                   along.
--cosmo-ruby <ruby.com>  Package the given cosmopolitan-built Ruby (an APE,
                   e.g. ruby.com) as the interpreter instead of the host
                   Ruby: the result is a single <scriptname>.com that runs
                   on Linux, Windows and macOS. The APE must be fully
                   self-contained (stdlib embedded in its ZIP store).
                   Dependency detection still runs under the host Ruby;
                   native-extension gems are rejected (pure-Ruby gems are
                   packed as usual).
                   When the given interpreter runs an embedded /zip/main.rb
                   (CosmoRuby builds do), the application is injected into
                   its ZIP store: no compiler is needed and the executable
                   starts without unpacking anything. Otherwise OCRAN falls
                   back to an APE launcher stub that extracts the
                   application at every start, and locates the cosmocc
                   toolchain to build that stub automatically (COSMOCC
                   environment variable, cosmocc in PATH, then conventional
                   install locations such as ~/.cosmocc/*/bin/cosmocc).
--cosmo <path>     Use the Cosmopolitan toolchain (cosmocc) at <path> to
                   build the launcher stub, overriding the automatic
                   toolchain lookup. <path> is the cosmocc executable or
                   its install dir. Given together with --cosmo-ruby it
                   forces the launcher-stub build even when the interpreter
                   supports ZIP packaging. Given without --cosmo-ruby, it
                   packages the host Ruby behind an APE stub. Console-only;
                   output defaults to <scriptname>.com.
                   (Alias: --cosmo-toolchain)

Native compilation (experimental):

--spinel           Compile script.rb ahead of time with Spinel
                   (https://github.com/matz/spinel) into a native executable
                   that needs no Ruby, instead of packaging the interpreter.
                   Spinel compiles a subset of Ruby: when the program is
                   outside it, OCRAN reports what in your code and in which
                   gems stands in the way. The script is not run at build
                   time. Requires the spinel command (SPINEL, PATH, or
                   ~/.local/bin); OCRAN explains how to install it.
--spinel-opt <arg> Pass <arg> to the spinel compiler (repeatable), e.g.
                   --spinel-opt --int-overflow=promote
--roundhouse       Compile a Rails application with Roundhouse
                   (https://github.com/rubys/roundhouse) and Spinel into a
                   native server binary. Give the application directory
                   instead of a script (default: the current directory).
                   The output is a directory (default <app>-spinel, or
                   --output/--output-dir) with the binary and the files it
                   serves. When the app is not covered yet, OCRAN shows
                   Roundhouse's analysis, including which gems it does not
                   support. Requires roundhouse, spinel and spin.
--roundhouse-opt <arg>  Pass <arg> to roundhouse (repeatable), e.g.
                   --roundhouse-opt --survey

WebAssembly (experimental):

--wasm[=ruby|picoruby]  Export the application as a web page that runs it
                   in the browser on WebAssembly: a folder (default
                   <scriptname>-wasm, or --output-dir) or a zip archive
                   (--output-zip, or an --output name ending in .zip) with
                   index.html, the runtime and the application.
                   ruby: ruby.wasm, CRuby with its standard library; needs
                   rbwasm (gem install ruby_wasm). Gems must be listed in
                   the application's Gemfile.
                   picoruby: PicoRuby, a 2 MB mruby-based runtime with its
                   own small library and no gems; needs nothing installed.
                   OCRAN reports what in the program and its gems may not
                   work there. The script is not run at build time.
--picoruby         Same as --wasm=picoruby.
--wasm-ruby <x.y>  The CRuby version for --wasm (4.0, 3.4, 3.3 or 3.2;
                   default: this Ruby's, when ruby.wasm has it).
--wasm-opt <arg>   Pass <arg> to `rbwasm build` (repeatable), used when the
                   application has gems.
EOF
    end

    # Pulls in Ocran::CosmoToolchain for the --cosmo/--cosmo-ruby options.
    #
    # Deliberately Kernel#load and not require_relative: OCRAN detects the
    # application's dependencies by diffing $LOADED_FEATURES around the
    # dependency run, and the "before" snapshot is taken *before* the command
    # line is parsed (Runner#initialize). Anything require'd from here would
    # therefore show up in that diff and be packed into the user's
    # application - packing OCRAN's own source file with it, and (because the
    # src prefix is the common parent of all source files) moving the whole
    # application down into a deeper src/ subdirectory. Kernel#load leaves
    # $LOADED_FEATURES untouched; the same idiom is used for
    # refine_pathname.rb above.
    def load_cosmo_toolchain
      load File.expand_path("cosmo_toolchain.rb", __dir__) unless defined? CosmoToolchain
    end

    def load_config_file
      load File.expand_path("config_file.rb", __dir__) unless defined? ConfigFile
    end

    # Option arities for the --config pre-scan so option values (such as
    # `--set-version-string Comments --config`) are never misread as switches.
    ONE_ARG_OPTIONS = %w[
      --output --output-dir --output-zip --bundle-id --dll --icon
      --set-file-version --file-version --set-product-version --product-version
      --set-requested-execution-level --uac-level --application-manifest --manifest
      --rubyopt --cosmo --cosmo-toolchain --cosmo-ruby --spinel-opt
      --roundhouse-opt --wasm-ruby --wasm-opt --static-runtime --runtime-dll
      --gemfile --innosetup
    ].freeze
    TWO_ARG_OPTIONS = %w[
      --set-version-string --version-string
      --set-resource-string --resource-string
    ].freeze

    # Mutually exclusive option groups: when a CLI argument selects one option
    # from a group, conflicting defaults from --config are stripped before
    # merging (while conflicting options both given on the CLI still raise).
    EXCLUSIVE_GROUPS = [
      %w[--output-dir --output-zip],
      %w[--windows --console],
      %w[--chdir-first --chdir-exe-dir],
      %w[--quiet --verbose],
    ].freeze

    # Single-value options (grouped with their aliases): when overridden on
    # the CLI, any earlier value from --config is dropped before Option#parse
    # validates paths/files (e.g. a missing default --icon or --gemfile).
    SCALAR_OVERRIDE_GROUPS = [
      %w[--output],
      %w[--output-dir],
      %w[--output-zip],
      %w[--bundle-id],
      %w[--icon],
      %w[--set-file-version --file-version],
      %w[--set-product-version --product-version],
      %w[--set-requested-execution-level --uac-level],
      %w[--application-manifest --manifest],
      %w[--rubyopt],
      %w[--cosmo --cosmo-toolchain],
      %w[--cosmo-ruby],
      %w[--wasm-ruby],
      %w[--static-runtime],
      %w[--gemfile],
      %w[--innosetup],
    ].freeze

    def option_arity(arg)
      return 2 if TWO_ARG_OPTIONS.include?(arg)
      return 1 if ONE_ARG_OPTIONS.include?(arg)

      0
    end
    private :option_arity

    def strip_overridden_config_args(cfg_args, cli_args)
      cli_flags = []
      i = 0
      while i < cli_args.size
        arg = cli_args[i]
        cli_flags << arg
        i += 1 + option_arity(arg)
      end

      drop = {}
      EXCLUSIVE_GROUPS.each do |group|
        present = group & cli_flags
        next if present.empty?

        (group - present).each { |other| drop[other] = true }
      end
      SCALAR_OVERRIDE_GROUPS.each do |group|
        next if (group & cli_flags).empty?

        group.each { |flag| drop[flag] = true }
      end
      return cfg_args if drop.empty?

      filtered = []
      i = 0
      while i < cfg_args.size
        arg = cfg_args[i]
        arity = option_arity(arg)
        if drop[arg]
          i += 1 + arity
        else
          filtered.concat(cfg_args[i, 1 + arity])
          i += 1 + arity
        end
      end
      filtered
    end
    private :strip_overridden_config_args

    # Extracts any --config <file> flags (before `--`) and prepends the
    # expanded arguments ahead of the remaining CLI arguments so explicit CLI
    # options always override config file defaults.
    def expand_config_args(argv)
      config_paths = []
      cli_args = []
      cli_passthrough = nil

      i = 0
      while i < argv.size
        arg = argv[i]
        if arg == "--"
          cli_passthrough = argv[(i + 1)..]
          break
        elsif arg == "--config"
          path = argv[i + 1]
          raise "--config requires an argument" if path.nil? || path.empty?
          config_paths << path
          i += 2
        else
          arity = option_arity(arg)
          cli_args.concat(argv[i, 1 + arity])
          i += 1 + arity
        end
      end

      return argv if config_paths.empty?

      load_config_file
      cfg_args = []
      cfg_passthrough = nil
      config_paths.each do |path|
        args, passthrough = ConfigFile.to_argv_and_passthrough(path)
        cfg_args.concat(args)
        cfg_passthrough = passthrough unless passthrough.nil?
      end

      merged = strip_overridden_config_args(cfg_args, cli_args) + cli_args
      passthrough = cli_passthrough || cfg_passthrough
      if passthrough
        merged << "--"
        merged.concat(passthrough)
      end
      merged
    end
    private :expand_config_args

    # The --gem-<group> options GemSpecQueryable.gem_inclusion_set knows,
    # and the file sets among them that --no-gem-<set> can take away.
    GEM_GROUPS = %i[minimal guess all full spec scripts files extras].freeze
    GEM_FILE_SETS = %i[scripts files extras].freeze

    # Warnings about the command line, for the caller to print once output
    # is set up.
    attr_reader :warnings

    # The value of an option that takes a path or name: the next argument,
    # which must be there and must not be empty.
    def required_argument(argv, option)
      value = argv.shift
      raise "#{option} requires an argument" if value.nil? || value.empty?

      value
    end
    private :required_argument

    # Whether a --gem-* option makes every gem be packed with all of its
    # scripts, which is what a build without the dependency run needs.
    def whole_gems?
      gem_options.any? { |negate, group, list| list.nil? && !negate && %i[all full spec scripts].include?(group) }
    end
    private :whole_gems?

    def parse(argv)
      argv = expand_config_args(argv)
      while (arg = argv.shift)
        case arg
        when "--dry-run"
          @options[:dry_run?] = true
        when /\A--(no-)?lzma\z/
          @options[:enable_compression?] = !$1
        when "--no-dep-run"
          @options[:run_script?] = false
        when "--add-all-core"
          @options[:add_all_core?] = true
        when "--output"
          @options[:output_override] = Pathname.new(required_argument(argv, arg)).expand_path
        when "--output-dir"
          @options[:output_dir] = Pathname.new(required_argument(argv, arg)).expand_path
        when "--output-zip"
          @options[:output_zip] = Pathname.new(required_argument(argv, arg)).expand_path
        when "--no-wrapper-exe"
          @options[:wrapper_exe?] = false
        when "--macosx-bundle"
          @options[:macosx_bundle?] = true
        when "--bundle-id"
          @options[:bundle_identifier] = required_argument(argv, arg)
        when "--dll"
          @options[:extra_dlls] << required_argument(argv, arg)
        when "--quiet"
          @options[:quiet?] = true
        when "--verbose"
          @options[:verbose?] = true
        when "--windows"
          @options[:force_windows?] = true
        when "--console"
          @options[:force_console?] = true
        when "--no-autoload"
          @options[:load_autoload?] = false
        when "--chdir-first"
          @options[:chdir_before?] = true
        when "--chdir-exe-dir"
          @options[:chdir_exe_dir?] = true
        when "--icon"
          path = required_argument(argv, arg)
          raise "Icon file #{path} not found" unless File.exist?(path)
          @options[:icon_filename] = Pathname.new(path).expand_path
        when "--set-version-string", "--version-string"
          key = argv.shift
          value = argv.shift
          raise "#{arg} requires a key and a value" unless key && value
          @options[:version_strings][key] = value
        when "--set-file-version", "--file-version"
          value = argv.shift
          raise "#{arg} requires a version string" unless value
          @options[:file_version] = value
        when "--set-product-version", "--product-version"
          value = argv.shift
          raise "#{arg} requires a version string" unless value
          @options[:product_version] = value
        when "--set-resource-string", "--resource-string"
          id = argv.shift
          value = argv.shift
          raise "#{arg} requires an id and a value" unless id && value
          @options[:resource_strings][id.to_i] = value
        when "--set-requested-execution-level", "--uac-level"
          level = argv.shift
          unless EXECUTION_LEVELS.include?(level)
            raise "#{arg} must be one of: #{EXECUTION_LEVELS.join(", ")}"
          end
          @options[:execution_level] = level
        when "--application-manifest", "--manifest"
          path = argv.shift
          raise "Manifest file #{path} not found" unless path && File.exist?(path)
          @options[:application_manifest] = Pathname.new(path).expand_path
        when "--rubyopt"
          # An empty value is meaningful: run with no RUBYOPT at all.
          @options[:rubyopt] = argv.shift or raise "#{arg} requires an argument"
        when "--cosmo", "--cosmo-toolchain"
          # Kept unresolved until validation: resolving here would report
          # "cosmocc ... is not executable" on a Windows build host, ahead of
          # the clearer "not supported when building on Windows" check.
          @options[:cosmo_cc] = required_argument(argv, arg)
        when "--spinel"
          @options[:spinel?] = true
        when "--spinel-opt"
          @options[:spinel_options] << required_argument(argv, arg)
        when "--roundhouse"
          @options[:roundhouse?] = true
        when /\A--wasm(?:=(.*))?\z/
          runtime = $1.nil? || $1.empty? ? "ruby" : $1
          @options[:wasm_runtime] =
            case runtime
            when "ruby", "ruby.wasm", "cruby" then :ruby
            when "picoruby" then :picoruby
            else raise "Unknown --wasm runtime #{runtime.inspect} (use --wasm=ruby or --wasm=picoruby)"
            end
        when "--picoruby"
          @options[:wasm_runtime] = :picoruby
        when "--wasm-ruby"
          @options[:wasm_ruby] = required_argument(argv, arg)
        when "--wasm-opt"
          @options[:wasm_options] << required_argument(argv, arg)
        when "--roundhouse-opt"
          @options[:roundhouse_options] << required_argument(argv, arg)
        when "--static-runtime"
          @options[:static_runtime] = Pathname.new(required_argument(argv, arg)).expand_path
        when "--runtime-dll"
          @options[:runtime_dlls] |= required_argument(argv, arg).split(",").map(&:strip).reject(&:empty?)
        when "--cosmo-ruby"
          load_cosmo_toolchain
          @options[:cosmo_ruby] = CosmoToolchain.resolve_ruby(argv.shift)
        when "--gemfile"
          path = required_argument(argv, arg)
          raise "Gemfile #{path} not found" unless File.exist?(path)
          @options[:gemfile] = Pathname.new(path).expand_path
        when "--innosetup"
          path = required_argument(argv, arg)
          raise "Inno Script #{path} not found" unless File.exist?(path)
          @options[:inno_setup_script] = Pathname.new(path).expand_path
        when "--no-autodll"
          @options[:auto_detect_dlls?] = false
        when "--version"
          require_relative "version"
          puts "Ocran #{VERSION}"
          raise SystemExit
        when "--no-warnings"
          @options[:warning?] = false
        when "--debug"
          @options[:enable_debug_mode?] = true
        when "--debug-extract"
          @options[:enable_debug_extract?] = true
        when "--"
          @options[:argv] = argv.dup
          argv.clear
          break
        when /\A--(no-)?enc\z/
          @options[:add_all_encoding?] = !$1
        when /\A--(no-)?gem-(\w+)(?:=(.*))?$/
          negate, group, list = $1, $2, $3
          group = group.to_sym
          if negate ? !GEM_FILE_SETS.include?(group) : !GEM_GROUPS.include?(group)
            raise "Invalid gem content detection option #{arg}: use " \
                  "#{GEM_GROUPS.map { |g| "--gem-#{g}" }.join(", ")} or " \
                  "#{GEM_FILE_SETS.map { |g| "--no-gem-#{g}" }.join(", ")}"
          end
          @options[:gem_options] << [negate, group, list&.split(",")]
        when "--help", "-h"
          puts usage
          raise SystemExit
        when /\A--./
          raise "Unknown option #{arg} (see ocran --help)"
        else
          @options[:inputs] << arg
        end
      end

      if roundhouse?
        raise "--dry-run cannot be used with --roundhouse" if dry_run?
        # A Rails application directory rather than a script: none of the
        # packaging below applies, and the application is not loaded.
        parse_roundhouse
        return
      end

      @options[:inputs].each do |arg|
        expanded = Dir.glob(arg)
        if expanded.empty?
          raise "#{arg} not found!" unless File.exist?(arg)
          expanded = [arg]
        end

        expanded.each do |f|
          if File.directory?(f)
            raise "#{f} is empty!" if Dir.empty?(f)
            # Canonicalize the root directory (e.g. /var -> /private/var on
            # macOS) so user-supplied paths share a common prefix with the
            # realpaths Ruby's require_relative records in $LOADED_FEATURES,
            # without dereferencing symlinks inside the directory.
            dir = begin
              Pathname.new(f).realpath
            rescue SystemCallError
              Pathname.new(f).expand_path
            end
            # If a directory is passed, we want all files under that directory
            @options[:source_files] += dir.find.reject(&:directory?)
          else
            path = Pathname.new(f).expand_path
            canonical = begin
              path.dirname.realpath / path.basename
            rescue SystemCallError
              path
            end
            @options[:source_files] << canonical
          end
        end
      end

      raise "No script file specified" if source_files.empty?

      @options[:script] = source_files.first

      if wasm_runtime
        raise "--dry-run cannot be used with --wasm" if dry_run?
        parse_wasm
      end

      if spinel?
        raise "--dry-run cannot be used with --spinel" if dry_run?
        reject_with_native_compilation("--spinel", output_dir: "--output-dir")
        # Spinel compiles the source; it never needs the program to run, and
        # running it would only pull OCRAN's dependency detection in.
        @options[:run_script?] = false
      end

      @options[:force_autoload?] = run_script? && load_autoload?

      @options[:output_executable] =
        if output_override
          # Windows runs a program only by its extension, so a name given
          # without .exe - `--output myapp`, as a build script shared with
          # Linux and macOS writes it - gets one there. .exe and .com names
          # are used as given.
          windows_target = static_runtime ? static_runtime_os == "windows" : Gem.win_platform?
          if windows_target && !output_override.extname?(".exe") && !output_override.extname?(".com")
            Pathname("#{output_override}.exe")
          else
            output_override
          end
        else
          executable = script
          # If debug mode is enabled, append "-debug" to the filename
          executable = executable.append_to_filename("-debug") if enable_debug_mode?
          # Build output files are created in the current directory.
          # APE binaries built with cosmocc conventionally use .com.
          ext = if cosmo?
                  ".com"
                elsif static_runtime
                  static_runtime_os == "windows" ? ".exe" : ""
                elsif Gem.win_platform?
                  ".exe"
                else
                  ""
                end
          executable.basename.sub_ext(ext).expand_path
        end

      if @options[:macosx_bundle?]
        bundle_base = output_override || script.basename
        @options[:macosx_bundle] = Pathname(bundle_base).sub_ext(".app").expand_path
      end

      if chdir_before? && chdir_exe_dir?
        raise "--chdir-first and --chdir-exe-dir cannot be used together"
      end

      if force_windows? && force_console?
        raise "--windows and --console cannot be used together"
      end

      if inno_setup_script && (output_dir || output_zip)
        raise "--innosetup cannot be combined with --output-dir or --output-zip"
      end

      unless run_script?
        # Without the dependency run nothing the script loads is detected,
        # so the libraries it needs must be named some other way.
        unless add_all_core?
          @warnings << "--no-dep-run without --add-all-core: the script is not run, so none of the " \
                       "standard library it requires is detected or packed"
        end
        if gemfile && !whole_gems?
          @warnings << "--no-dep-run with --gemfile but without --gem-all or --gem-full: the script " \
                       "is not run, so no gem file it loads is detected, and the gems are packed " \
                       "without their scripts"
        end
      end

      @options[:use_inno_setup?] = !!inno_setup_script

      @options[:verbose?] &&= !quiet?

      @options[:windowed?] = (script.extname?(".rbw") || force_windows?) && !force_console?

      if inno_setup_script
        if enable_debug_extract?
          raise "The --debug-extract option conflicts with use of Inno Setup"
        end

        if enable_compression?
          raise "LZMA compression must be disabled (--no-lzma) when using Inno Setup"
        end

        unless chdir_before?
          raise "Chdir-first mode must be enabled (--chdir-first) when using Inno Setup"
        end
      end

      if output_dir && output_zip
        raise "--output-dir and --output-zip cannot be used together"
      end

      if cosmo?
        opt = cosmo_cc ? "--cosmo" : "--cosmo-ruby"

        if Gem.win_platform?
          raise "#{opt} is not supported when building on Windows (build the APE package on a Linux/macOS host)"
        end

        if force_windows?
          raise "--windows cannot be used with #{opt}: cosmocc has no GUI (stubw) equivalent; APE stubs are console-only"
        end

        load_cosmo_toolchain

        # A cosmopolitan Ruby that runs an embedded /zip/main.rb can carry
        # the application inside its own ZIP store, which needs no compiler
        # and no launcher stub at all - so that is what --cosmo-ruby does
        # on its own. Naming a toolchain with --cosmo is the way to ask for
        # the launcher stub explicitly; the other output formats
        # (--output-dir, --output-zip, --innosetup, --macosx-bundle) are
        # directory layouts rather than a single binary, so they keep using
        # it too.
        @options[:cosmo_zip?] =
          !!cosmo_ruby && !cosmo_cc && !single_binary_output_conflict &&
          CosmoToolchain.zip_main_support?(cosmo_ruby)

        unless cosmo_zip?
          # The APE stub is compiled with cosmocc. --cosmo names that
          # toolchain explicitly; otherwise it is discovered on the build
          # host (COSMOCC, PATH, conventional install locations), so one
          # option is still enough. Resolved here, before the dependency
          # run, so a missing toolchain fails fast.
          @options[:cosmo_cc] = CosmoToolchain.require_cc(cosmo_cc)
        end
      end

      if macosx_bundle && (output_dir || output_zip || inno_setup_script)
        raise "--macosx-bundle cannot be combined with --output-dir, --output-zip, or --innosetup"
      end

      if static_runtime
        reject_with_static_runtime
        raise "#{static_runtime} is not a directory" unless static_runtime.directory?
      end
      raise "--runtime-dll needs --static-runtime" if runtime_dlls.any? && !static_runtime

      if dry_run?
        %w[--spinel --roundhouse --wasm --static-runtime].zip([spinel?, roundhouse?, wasm_runtime, static_runtime]).each do |name, given|
          raise "--dry-run cannot be used with #{name}" if given
        end
      end
    end

    # --static-runtime produces one executable from a prebuilt runtime, so neither
    # the other output formats nor what only the C stub implements apply.
    def reject_with_static_runtime
      conflicts = {
        "--output-dir" => output_dir,
        "--output-zip" => output_zip,
        "--innosetup" => inno_setup_script,
        "--macosx-bundle" => @options[:macosx_bundle?],
        "--cosmo/--cosmo-ruby" => cosmo?,
        "--spinel/--roundhouse" => spinel? || roundhouse?,
        "--wasm" => wasm_runtime,
        "--debug-extract" => enable_debug_extract?,
        "--dry-run" => dry_run?,
      }
      conflicts.each do |name, given|
        raise "#{name} cannot be used with --static-runtime" if given
      end
    end
    private :reject_with_static_runtime

    # Validates --wasm and works out where the site goes: a zip archive for
    # --output-zip or an --output name ending in .zip, a folder otherwise.
    def parse_wasm
      mode = wasm_runtime == :picoruby ? "--wasm=picoruby" : "--wasm"
      reject_with_native_compilation(mode, output_zip: false)
      raise "#{mode} cannot be used with --spinel or --roundhouse" if spinel? || roundhouse?
      raise "--output-dir and --output-zip cannot be used together" if output_dir && output_zip

      suffix = wasm_runtime == :picoruby ? "-picoruby" : "-wasm"
      if output_zip || output_override&.extname?(".zip")
        @options[:wasm_zip?] = true
        @options[:wasm_output] = output_zip || output_override
      else
        @options[:wasm_output] = output_dir || output_override ||
                                 Pathname("#{script.basename(".*")}#{suffix}").expand_path
      end
      # Nothing runs at build time: the browser is where the program runs.
      @options[:run_script?] = false
    end
    private :parse_wasm

    # Validates --roundhouse and works out the application and the output
    # directory.
    def parse_roundhouse
      raise "--static-runtime cannot be used with --roundhouse" if static_runtime
      raise "--roundhouse takes one Rails application directory" if @options[:inputs].size > 1
      reject_with_native_compilation("--roundhouse")
      raise "--spinel and --roundhouse cannot be used together (--roundhouse compiles with Spinel already)" if spinel?

      input = Pathname(@options[:inputs].first || Dir.pwd).expand_path
      raise "#{input} not found!" unless input.exist?

      app = rails_root(input.directory? ? input : input.dirname)
      unless app
        raise "#{input} is not a Rails application (no config/application.rb in it or above it); " \
              "--roundhouse compiles a Rails app - use --spinel for a plain script"
      end

      output = output_dir || output_override || Pathname("#{app.basename}-spinel").expand_path
      raise "The output directory #{output} would overwrite the application itself" if output == app

      @options[:roundhouse_app] = app
      @options[:roundhouse_output] = output
      @options[:run_script?] = false
      @options[:force_autoload?] = false
      @options[:verbose?] &&= !quiet?
    end
    private :parse_roundhouse

    # The Rails application root at or above the given directory.
    def rails_root(dir)
      dir.ascend.find { |d| (d + "config" + "application.rb").file? }
    end
    private :rails_root

    # Native compilation produces a program, not a package of one, so the
    # options that shape a package do not apply to it.
    def reject_with_native_compilation(mode, output_dir: nil, output_zip: true)
      conflicts = {
        "--innosetup" => inno_setup_script,
        "--macosx-bundle" => @options[:macosx_bundle?],
        "--cosmo/--cosmo-ruby" => cosmo?,
        "--windows" => force_windows?,
        "--icon" => icon_filename,
      }
      conflicts[output_dir] = self.output_dir if output_dir
      conflicts["--output-zip"] = self.output_zip if output_zip
      conflicts.each do |name, given|
        raise "#{name} cannot be used with #{mode}" if given
      end
    end
    private :reject_with_native_compilation

    def add_all_core? = @options[__method__]

    def add_all_encoding? = @options[__method__]

    def application_manifest = @options[__method__]

    def argv = @options[__method__]

    def bundle_identifier = @options[__method__]

    def macosx_bundle = @options[__method__]

    def auto_detect_dlls? = @options[__method__]

    def chdir_before? = @options[__method__]

    def chdir_exe_dir? = @options[__method__]
    def cosmo_cc = @options[__method__]

    def cosmo_ruby = @options[__method__]

    # Directory of the static runtime given with --static-runtime, or nil.
    def static_runtime = @options[__method__]

    def static_runtime? = !!static_runtime

    # The operating system the --static-runtime runtime is for, from its
    # runtime.json ("windows" when that cannot be read yet).
    def static_runtime_os
      require "json"
      JSON.parse(File.read(File.join(static_runtime, "runtime.json"))).fetch("os", "windows")
    rescue SystemCallError, JSON::ParserError
      "windows"
    end

    # C libraries --runtime-dll ships as DLLs next to the executable.
    def runtime_dlls = @options[__method__]

    # True when the application is packaged by injecting it into the ZIP
    # store of the cosmopolitan Ruby itself: no cosmocc, no launcher stub,
    # and no extraction to a temporary directory at run time.
    def cosmo_zip? = @options[__method__]

    # Output formats that are not a single self-contained binary, and
    # therefore cannot be produced by injecting into the interpreter.
    def single_binary_output_conflict
      output_dir || output_zip || inno_setup_script || @options[:macosx_bundle?]
    end
    private :single_binary_output_conflict

    # True when the build produces an APE (Actually Portable Executable),
    # i.e. an APE launcher stub is used: an explicit toolchain (--cosmo), a
    # cosmopolitan Ruby payload (--cosmo-ruby, whose toolchain is inferred),
    # or both.
    def cosmo? = !!(cosmo_cc || cosmo_ruby)

    def dry_run? = @options[__method__]

    def enable_compression? = @options[__method__]

    def enable_debug_extract? = @options[__method__]

    def enable_debug_mode? = @options[__method__]

    def execution_level = @options[__method__]

    def extra_dlls = @options[__method__]

    def file_version = @options[__method__]

    def force_autoload? = @options[__method__]

    def force_console? = @options[__method__]

    def force_windows? = @options[__method__]

    def gem_options = @options[__method__]

    def gemfile = @options[__method__]

    def icon_filename = @options[__method__]

    def inno_setup_script = @options[__method__]

    def load_autoload? = @options[__method__]

    def output_dir = @options[__method__]

    def output_executable = @options[__method__]

    def output_override = @options[__method__]

    def output_zip = @options[__method__]

    def product_version = @options[__method__]

    def quiet? = @options[__method__]

    def resource_strings = @options[__method__]

    def wrapper_exe? = @options[__method__]

    def rubyopt = @options[__method__]

    def roundhouse? = @options[__method__]

    # The root directory of the Rails application --roundhouse compiles.
    def roundhouse_app = @options[__method__]

    def roundhouse_options = @options[__method__]

    # The directory --roundhouse writes the binary and its files to.
    def roundhouse_output = @options[__method__]

    def spinel? = @options[__method__]

    def spinel_options = @options[__method__]

    # :ruby (ruby.wasm) or :picoruby with --wasm, else nil.
    def wasm_runtime = @options[__method__]

    def wasm_options = @options[__method__]

    def wasm_ruby = @options[__method__]

    # The folder or zip archive --wasm writes.
    def wasm_output = @options[__method__]

    def wasm_zip? = @options[__method__]

    def run_script? = @options[__method__]

    def script = @options[__method__]

    # The names Bundler accepts for a Gemfile, most common first.
    GEMFILE_NAMES = %w[Gemfile gems.rb].freeze
    private_constant :GEMFILE_NAMES

    # The Gemfile the application runs under: the one named by --gemfile,
    # or else the nearest Gemfile at or above the script's directory, which
    # is where Bundler itself would look. Returns nil when the application
    # has no Gemfile at all.
    #
    # This is how the application's own bundle is told apart from whatever
    # bundle OCRAN happens to have been started under. Running
    # `bundle exec ocran app.rb` from the application's own directory is the
    # ordinary case, and there the two are the same file; packaging some
    # other project from inside this one's bundle is not.
    def application_gemfile
      return gemfile if gemfile

      dir = script.expand_path.dirname
      loop do
        GEMFILE_NAMES.each do |name|
          candidate = dir + name
          return candidate if candidate.file?
        end
        parent = dir.parent
        return nil if parent == dir

        dir = parent
      end
    end

    def source_files = @options[__method__]

    def use_inno_setup? = @options[__method__]

    def verbose? = @options[__method__]

    def version_strings = @options[__method__]

    def warning? = @options[__method__]

    def windowed?
      if static_runtime?
        # The runtime decides, not the build host. For a runtime that is
        # not for Windows only an explicit --windows counts, so that the
        # builder can reject it; a .rbw script is just a script there.
        return static_runtime_os == "windows" ? @options[:windowed?] : force_windows?
      end
      return false unless Gem.win_platform?
      @options[:windowed?]
    end

    # Where the compiled launcher stubs live (StubBuilder::STUB_PATH and
    # STUBW_PATH). A released gem ships them; a git checkout, such as
    # Bundler's `gem "ocran", git: ...`, has only their sources in src/.
    STUB_DIR = File.expand_path("../../share/ocran", __dir__)

    # The prebuilt stub the build will copy, or nil when it copies none:
    # native compilation, --wasm, --static-runtime and --cosmo-ruby's ZIP
    # mode use no stub, --cosmo compiles its own, and installer, directory
    # and zip output only need one for the wrapper executable.
    def prebuilt_stub
      return nil if dry_run? || spinel? || roundhouse? || wasm_runtime || static_runtime? || cosmo_zip? || cosmo_cc
      return nil if (inno_setup_script || output_dir || output_zip) && !wrapper_exe?

      name = if !Gem.win_platform? then "stub"
             elsif windowed? && !macosx_bundle then "stubw.exe"
             else "stub.exe"
             end
      File.join(STUB_DIR, name)
    end

    # Fails when the build needs a stub that was never compiled. Checked
    # before the dependency run, which can take minutes, since the build
    # would otherwise end in a bare ENOENT for the stub after it.
    def check_prebuilt_stub(path = prebuilt_stub)
      return if path.nil? || File.exist?(path)

      root = File.dirname(STUB_DIR, 2)
      build = if RUBY_PLATFORM.include?("mswin")
                "`nmake -f Makefile.mswin install` in #{File.join(root, "src")} from a Visual Studio developer prompt"
              elsif Gem.win_platform?
                "`ridk exec make -C src install` in #{root}"
              else
                "`make -C src install` in #{root}"
              end
      message = "The launcher stub #{path} has not been built (OCRAN from a git checkout " \
                "ships only its sources): run #{build}"
      message += ", or pass --no-wrapper-exe to skip the wrapper executable" if inno_setup_script || output_dir || output_zip
      raise message
    end
  end
end
