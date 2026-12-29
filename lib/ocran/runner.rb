# frozen_string_literal: true
load File.expand_path("../ocran.rb", __dir__)

module Ocran
  class Runner
    load File.expand_path("command_output.rb", __dir__)
    include CommandOutput

    # Errors that describe a problem with the input or the build host - an
    # invalid option, a missing file, a path OCRAN cannot write, a value too
    # large for the executable format - rather than a bug in OCRAN. They
    # are reported by their message; a backtrace would only bury it. Any
    # other exception is a bug and keeps Ruby's full report.
    USER_ERRORS = [RuntimeError, ArgumentError, SystemCallError, IOError].freeze

    # Reports a USER_ERRORS exception and exits. With --verbose the
    # backtrace is shown too, for when the message is not enough.
    def user_error(e)
      message = e.instance_of?(RuntimeError) ? e.message : "#{e.message} (#{e.class})"
      error message
      STDERR.puts e.backtrace.map { |line| "\tfrom #{line}" } if @option&.verbose? && e.backtrace
      exit false
    end

    def initialize
      load File.expand_path("runtime_environment.rb", __dir__)
      @pre_env = RuntimeEnvironment.save

      load File.expand_path("option.rb", __dir__)
      @option = Option.new.tap do |opt|
        opt.parse(ARGV)
        opt.check_prebuilt_stub
      rescue *USER_ERRORS => e
        # Invalid option arguments, usually; report them as such.
        user_error e
      else
        # Update ARGV with the parsed command line arguments to pass to
        # the user's script. This ensures the script executes based on
        # the user-specified arguments.
        ARGV.replace(opt.argv)
      end

      Ocran.option = @option
      @option.warnings.each { |message| warning message }

      @ignore_modules = ObjectSpace.each_object(Module).to_a
      if defined?(::Ruby::Box) && ::Ruby::Box.enabled?
        # Creating a Ruby::Box clones pre-existing modules (Gem,
        # RubyInstaller::Runtime, ...) as new Module objects and copies
        # Object's built-in lazy autoloads onto the box itself. Record their
        # names so attempt_load_autoload does not spuriously trigger RubyGems'
        # internal autoloads (e.g. Gem::SpecFetcher -> net/http) inside boxes.
        @ignore_module_names = @ignore_modules.filter_map { |mod| mod.name }.to_h { |name| [name, true] }
        @ignore_top_autoloads = Object.constants.select { |c| Object.autoload?(c) }.to_h { |c| [c, true] }
      end
    end

    def run
      at_exit do
        if $!.nil? or $!.kind_of?(SystemExit)
          build
          exit
        end
      end

      exit unless @option.run_script?
      if @option.gemfile
        apply_gemfile_to_bundler_env
      else
        warn_about_foreign_bundle
      end
      expose_bundle_install_path
      say "Loading script to check dependencies"
      $PROGRAM_NAME = @option.script.to_s
    end

    # --gemfile names the Gemfile the application runs under, so it has to
    # govern the dependency run as well, not just the later Gemfile scan.
    # The script is loaded in this very process, and a BUNDLE_GEMFILE
    # inherited from the environment would otherwise win: invoke OCRAN from
    # inside another project's `bundle exec` and the script's
    # `require "bundler/setup"` sets up that project's bundle instead of the
    # application's. Gems only the application's Gemfile provides are then
    # missing, and local development gems declared with `path:` or `gemspec`
    # always are, since they exist nowhere else. The dependency run dies with
    # a LoadError before anything can be packed (github issue #34).
    def apply_gemfile_to_bundler_env
      gemfile = @option.gemfile.to_s
      active = active_bundler_gemfile

      ENV["BUNDLE_GEMFILE"] = gemfile
      return if active.nil? || same_file?(active, gemfile)

      # Past this point the ambient bundle is a different one, so anything
      # else describing it has to go: BUNDLE_LOCKFILE names the lockfile of
      # the bundle being displaced, and Bundler would sooner believe it than
      # the Gemfile we just pointed it at.
      ENV.delete("BUNDLE_LOCKFILE")
      return unless defined?(Bundler) && Bundler.respond_to?(:reset!)

      # `bundle exec` puts -rbundler/setup in RUBYOPT as well, so the wrong
      # bundle may already be set up by the time this runs. The variable
      # alone is then too late: bundler/setup sits in $LOADED_FEATURES, and
      # the script's own `require "bundler/setup"` would be a no-op. Drop
      # Bundler's memoized state and let it be set up afresh, against the
      # Gemfile we were given.
      verbose "Rebinding Bundler from #{active} to #{gemfile}"
      Bundler.reset!
      $LOADED_FEATURES.delete_if { |feature| feature.match?(RuntimeEnvironment::BUNDLER_SETUP_FEATURE) }
    end

    # Without --gemfile the dependency run inherits whatever bundle the
    # environment carries, and when that is some other project's bundle the
    # script's own gems are simply absent. The failure that follows is a
    # LoadError from deep inside the script, which says nothing about the
    # bundle being the wrong one, so say it here while the reason is still
    # visible.
    def warn_about_foreign_bundle
      # Only when a bundle really is set up. BUNDLE_GEMFILE alone is
      # inherited by any child process and governs nothing on its own.
      return unless @pre_env.bundler_setup_loaded?

      active = active_bundler_gemfile
      return if active.nil? || active.empty?

      app_gemfile = @option.application_gemfile
      return if app_gemfile && same_file?(active, app_gemfile)

      warning "Running under Bundler with #{active}, which is not the Gemfile " \
              "#{@option.script} runs under" +
              (app_gemfile ? "; pass --gemfile #{app_gemfile} to package against that bundle" : "")
    end

    # `bundle install` puts the gems where Bundler is configured to put them,
    # and a configured path - `bundle config set path vendor/bundle`, which is
    # what ruby/setup-ruby's `bundler-cache: true` does - is a place only
    # Bundler looks. The dependency run loads the script as plain Ruby, so
    # its first `require` of a gem from such a bundle raised LoadError
    # although the bundle was installed (github issue #61).
    #
    # Add the bundle's install directory to the gem path. Its gems become
    # visible exactly as if they had been installed into Ruby's own gem
    # directory, and nothing more: setting the bundle up would also hide
    # every gem the Gemfile does not list, breaking scripts that work today.
    # A bundle installed into the system gems, the ordinary case outside CI,
    # changes nothing, and under `bundle exec` Bundler has already put its
    # gems on the gem path.
    def expose_bundle_install_path
      return if @pre_env.bundler_setup_loaded?

      gemfile = @option.application_gemfile or return
      path = bundle_install_path(gemfile) or return
      return if Gem.path.any? { |gem_path| same_file?(gem_path, path) }

      verbose "Adding #{path}, where the bundle of #{gemfile} is installed, to the gem path"
      Gem.paths = { "GEM_HOME" => Gem.dir, "GEM_PATH" => (Gem.path + [path]).join(File::PATH_SEPARATOR) }
    end

    # Ruby run in a child process to print where Bundler installs the bundle
    # of BUNDLE_GEMFILE, or nothing when that is the system gems.
    BUNDLE_PATH_QUERY = <<~RUBY
      require "bundler"
      print Bundler.bundle_path unless Bundler.configured_bundle_path.use_system_gems?
    RUBY
    private_constant :BUNDLE_PATH_QUERY

    # The directory the bundle of the given Gemfile is installed into when
    # that is not the system gems, or nil. Bundler decides it from its
    # settings - .bundle/config beside the Gemfile, the user's configuration
    # and BUNDLE_* variables - without evaluating the Gemfile.
    #
    # Asked in a child process: loading Bundler here, before the dependency
    # run, would put Bundler's files among the script's loaded features and
    # pack them into every application with a Gemfile.
    def bundle_install_path(gemfile)
      env = { "BUNDLE_GEMFILE" => gemfile.to_s, "RUBYOPT" => nil, "BUNDLER_SETUP" => nil }
      path = IO.popen(env, [RbConfig.ruby, "-e", BUNDLE_PATH_QUERY], err: File::NULL) { |io| io.read }
      return nil unless $?.success? && !path.empty? && File.directory?(path)

      path
    rescue SystemCallError => e
      verbose "Could not ask Bundler where the bundle of #{gemfile} is installed: #{e.message}"
      nil
    end

    # The Gemfile this process was started against, if any.
    def active_bundler_gemfile
      return ENV["BUNDLE_GEMFILE"] unless ENV["BUNDLE_GEMFILE"].to_s.empty?
      return nil unless defined?(Bundler) && Bundler.respond_to?(:default_gemfile)

      Bundler.default_gemfile.to_s
    rescue StandardError
      # Bundler raises when there is no Gemfile anywhere above the working
      # directory, which just means there is no ambient bundle to displace.
      nil
    end

    def same_file?(a, b)
      File.identical?(a, b) || File.expand_path(a) == File.expand_path(b)
    end

    # Force loading autoloaded constants. Searches through all modules
    # (and hence classes), and checks their constants for autoloaded
    # ones, then attempts to load them.
    def attempt_load_autoload(ignore_modules = [])
      checked_modules = ignore_modules.inject({}) { |h, mod| h[mod] = true; h }
      box_enabled = defined?(::Ruby::Box) && ::Ruby::Box.enabled?
      ignore_names = box_enabled ? (@ignore_module_names || {}) : nil
      ignore_top = box_enabled ? (@ignore_top_autoloads || {}) : nil
      while ObjectSpace.each_object(Module).count { |mod|
        next if checked_modules.include?(mod)
        if box_enabled && !mod.is_a?(::Ruby::Box) && (name = mod.name) && ignore_names[name]
          checked_modules[mod] = true
          next
        end
        is_box = box_enabled && mod.is_a?(::Ruby::Box)
        mod.constants.each do |const|
          next if is_box && ignore_top[const]
          next unless mod.autoload?(const)
          say "Attempting to trigger autoload of #{mod}::#{const}"
          begin
            mod.const_get(const)
          rescue ScriptError, StandardError => e
            # Some autoload constants may throw exceptions beyond the expected
            # errors. This includes issues dependent on the system or execution
            # environment, so it is preferable to ignore exceptions other than
            # critical errors.
            warning "#{mod}::#{const} loading failed: #{e.message}"
          rescue SystemExit => e
            # Some libraries exit when an optional dependency is missing -
            # rdoc/servlet.rb aborts without webrick, which Ruby 3.4 no
            # longer ships. That ended the whole build (exit 1) over a
            # constant the application never asked for; the abort message
            # went to stderr ahead of the buffered progress output.
            warning "#{mod}::#{const} loading exited (status #{e.status})" \
                    "#{e.message == "exit" ? "" : ": #{e.message}"}"
          end
        end
        checked_modules[mod] = true
      }.nonzero?
        # Loops until all constants have been checked.
      end
    end

    def build
      # Native compilation hands the source to an ahead-of-time compiler, and
      # --wasm to a WebAssembly runtime; nothing was loaded, and none of the
      # packaging below applies.
      if @option.spinel? || @option.roundhouse? || @option.wasm_runtime
        Dir.chdir(@pre_env.pwd)
        if @option.wasm_runtime
          require_relative "wasm_builder"
          WasmBuilder.new(@option).build
        elsif @option.roundhouse?
          require_relative "roundhouse_builder"
          RoundhouseBuilder.new(@option).build
        else
          require_relative "spinel_builder"
          SpinelBuilder.new(@option).build
        end
        return
      end

      # If the script was run and autoload is enabled, attempt to autoload libraries.
      if @option.force_autoload?
        attempt_load_autoload(@ignore_modules)
      end

      @post_env = RuntimeEnvironment.save
      # NOTE: From this point, $LOADED_FEATURES has been captured, so it is now
      # safe to call require_relative.

      ENV.replace(@pre_env.env)

      # It might be useful to reset the current directory to the point where the
      # command was launched, especially when implementing the builder object.
      Dir.chdir(@pre_env.pwd)

      require_relative "direction"
      direction = Direction.new(@post_env, @pre_env, @option)

      if @option.use_inno_setup?
        # Native on Windows; on POSIX allow it when an ISCC command is
        # available (e.g. via Wine wrapper scripts or in tests). Checked
        # here, before the files are collected, so a missing ISCC fails fast.
        require_relative "inno_setup_script_builder"
        if InnoSetupScriptBuilder.iscc_available?
          direction.build_inno_setup_installer
        else
          raise "Inno Setup is only supported on Windows (no ISCC command found in PATH)"
        end
      elsif @option.macosx_bundle
        direction.build_macosx_bundle(@option.macosx_bundle)
      elsif @option.output_dir
        direction.build_output_dir(@option.output_dir)
      elsif @option.output_zip
        direction.build_zip(@option.output_zip)
      elsif @option.static_runtime?
        direction.build_static_runtime_exe
      elsif @option.cosmo_zip?
        direction.build_cosmo_zip_exe
      else
        direction.build_stab_exe
      end
    rescue *USER_ERRORS => e
      user_error e
    end
  end
end
