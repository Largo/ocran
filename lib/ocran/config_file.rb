# frozen_string_literal: true

# NOTE: Deliberately zero `require` statements. This file is loaded via
# Kernel#load during CLI option parsing (before OCRAN snapshots
# $LOADED_FEATURES for dependency detection), so requiring yaml/psych here
# would pollute the diff and pack yaml into every user application.

module Ocran
  # Parses a declarative OCRAN YAML configuration file (e.g. ocran.yml) into
  # standard CLI arguments consumed by Ocran::Option#parse.
  #
  # Supported subset of YAML:
  #   - Comments (# ...) and blank lines
  #   - Top-level `key: scalar` (strings, booleans, integers)
  #   - Top-level `key:` followed by indented `- item` lists
  #   - Top-level `key:` followed by indented `subkey: value` maps
  #   - Inline flow arrays `[a, b]`
  module ConfigFile
    SCALAR_OPTIONS = {
      "output" => "--output",
      "output_dir" => "--output-dir",
      "output_zip" => "--output-zip",
      "gemfile" => "--gemfile",
      "icon" => "--icon",
      "bundle_id" => "--bundle-id",
      "rubyopt" => "--rubyopt",
      "innosetup" => "--innosetup",
      "static_runtime" => "--static-runtime",
      "cosmo" => "--cosmo",
      "cosmo_ruby" => "--cosmo-ruby",
      "wasm_ruby" => "--wasm-ruby",
      "file_version" => "--set-file-version",
      "product_version" => "--set-product-version",
      "execution_level" => "--set-requested-execution-level",
      "application_manifest" => "--application-manifest",
    }.freeze

    ARRAY_OPTIONS = {
      "dlls" => "--dll",
      "runtime_dlls" => "--runtime-dll",
      "spinel_opts" => "--spinel-opt",
      "roundhouse_opts" => "--roundhouse-opt",
      "wasm_opts" => "--wasm-opt",
    }.freeze

    HASH_OPTIONS = {
      "version_strings" => "--set-version-string",
      "resource_strings" => "--set-resource-string",
    }.freeze

    BOOLEAN_OPTIONS = {
      "add_all_core" => "--add-all-core",
      "no_enc" => "--no-enc",
      "no_dep_run" => "--no-dep-run",
      "no_autoload" => "--no-autoload",
      "no_autodll" => "--no-autodll",
      "no_lzma" => "--no-lzma",
      "no_wrapper_exe" => "--no-wrapper-exe",
      "macosx_bundle" => "--macosx-bundle",
      "windows" => "--windows",
      "console" => "--console",
      "chdir_first" => "--chdir-first",
      "chdir_exe_dir" => "--chdir-exe-dir",
      "debug" => "--debug",
      "debug_extract" => "--debug-extract",
      "quiet" => "--quiet",
      "verbose" => "--verbose",
      "dry_run" => "--dry-run",
      "spinel" => "--spinel",
      "roundhouse" => "--roundhouse",
    }.freeze

    GEM_MODES = %w[minimal guess all full spec].freeze

    module_function

    def to_argv(path)
      args, passthrough = to_argv_and_passthrough(path)
      if passthrough && !passthrough.empty?
        args + ["--"] + passthrough
      else
        args
      end
    end

    # Returns [option_and_input_args, passthrough_args_or_nil] separately so
    # callers never have to scan for a "--" delimiter that could also appear
    # as a literal option value (e.g. a version string).
    def to_argv_and_passthrough(path)
      raise "Config file #{path} not found" unless File.file?(path)

      data = parse_yaml(File.read(path, encoding: "UTF-8"), path)
      build_argv_parts(data, path)
    end

    def build_argv(data, path)
      args, passthrough = build_argv_parts(data, path)
      if passthrough && !passthrough.empty?
        args + ["--"] + passthrough
      else
        args
      end
    end

    def build_argv_parts(data, path)
      argv = []
      inputs = []
      passthrough = nil

      data.each do |key, value|
        if key == "script"
          inputs.unshift(value.to_s) unless value.nil? || value.to_s.empty?
        elsif key == "files"
          unless value.is_a?(Array)
            raise "Config #{path}: 'files' must be a list"
          end
          inputs.concat(value.map(&:to_s))
        elsif key == "args"
          unless value.is_a?(Array)
            raise "Config #{path}: 'args' must be a list"
          end
          passthrough = value.map(&:to_s)
        elsif key == "gem_mode"
          mode = value.to_s
          unless GEM_MODES.include?(mode)
            raise "Config #{path}: invalid gem_mode #{mode.inspect} (use #{GEM_MODES.join(", ")})"
          end
          argv << "--gem-#{mode}"
        elsif key == "wasm"
          if value == true
            argv << "--wasm"
          elsif value && value != false
            argv << "--wasm=#{value}"
          end
        elsif SCALAR_OPTIONS.key?(key)
          argv << SCALAR_OPTIONS[key] << value.to_s unless value.nil?
        elsif ARRAY_OPTIONS.key?(key)
          unless value.is_a?(Array)
            raise "Config #{path}: '#{key}' must be a list"
          end
          value.each { |item| argv << ARRAY_OPTIONS[key] << item.to_s }
        elsif HASH_OPTIONS.key?(key)
          unless value.is_a?(Hash)
            raise "Config #{path}: '#{key}' must be a mapping"
          end
          value.each { |k, v| argv << HASH_OPTIONS[key] << k.to_s << v.to_s }
        elsif BOOLEAN_OPTIONS.key?(key)
          argv << BOOLEAN_OPTIONS[key] if value == true
        else
          raise "Config #{path}: unknown key #{key.inspect}"
        end
      end

      argv.concat(inputs)
      [argv, passthrough]
    end

    def parse_yaml(content, path)
      result = {}
      current_key = nil

      content.each_line.with_index(1) do |raw_line, lineno|
        line = strip_comment(raw_line).rstrip
        next if line.strip.empty?

        if line.start_with?(" ", "\t")
          raise "Config #{path}:#{lineno}: unexpected indentation" unless current_key

          trimmed = line.lstrip
          if trimmed.start_with?("- ") || trimmed == "-"
            result[current_key] = [] if result[current_key].nil?
            unless result[current_key].is_a?(Array)
              raise "Config #{path}:#{lineno}: cannot mix list item into mapping '#{current_key}'"
            end
            result[current_key] << parse_scalar(trimmed.sub(/\A-\s*/, ""))
          elsif (m = trimmed.match(/\A([^:]+?):\s*(.*)\z/))
            result[current_key] = {} if result[current_key].nil?
            unless result[current_key].is_a?(Hash)
              raise "Config #{path}:#{lineno}: cannot mix mapping entry into list '#{current_key}'"
            end
            subkey = unquote(m[1].strip)
            result[current_key][subkey] = parse_scalar(m[2].strip)
          else
            raise "Config #{path}:#{lineno}: invalid indented line #{trimmed.inspect}"
          end
        elsif (m = line.match(/\A([A-Za-z0-9_-]+):\s*(.*)\z/))
          key = m[1]
          val = m[2].strip
          if val.empty?
            result[key] = nil
            current_key = key
          elsif val.start_with?("[") && val.end_with?("]")
            inner = val[1..-2].strip
            result[key] = inner.empty? ? [] : split_flow_array(inner).map { |v| parse_scalar(v) }
            current_key = nil
          else
            result[key] = parse_scalar(val)
            current_key = nil
          end
        else
          raise "Config #{path}:#{lineno}: syntax error #{line.inspect}"
        end
      end

      result
    end

    def strip_comment(line)
      in_single = false
      in_double = false
      i = 0
      while i < line.length
        ch = line[i]
        if ch == "'" && !in_double
          in_single = !in_single
        elsif ch == '"' && !in_single
          in_double = !in_double
        elsif ch == "\\" && in_double
          i += 1
        elsif ch == "#" && !in_single && !in_double && (i == 0 || line[i - 1] =~ /\s/)
          return line[0...i]
        end
        i += 1
      end
      line
    end

    def split_flow_array(inner)
      items = []
      buf = +""
      in_single = false
      in_double = false
      i = 0
      while i < inner.length
        ch = inner[i]
        if ch == "'" && !in_double
          in_single = !in_single
          buf << ch
        elsif ch == '"' && !in_single
          in_double = !in_double
          buf << ch
        elsif ch == "\\" && in_double && i + 1 < inner.length
          buf << ch << inner[i + 1]
          i += 1
        elsif ch == "," && !in_single && !in_double
          items << buf.strip
          buf = +""
        else
          buf << ch
        end
        i += 1
      end
      items << buf.strip unless buf.strip.empty?
      items
    end

    def unquote(str)
      if str.length >= 2 && str.start_with?('"') && str.end_with?('"')
        str[1..-2].gsub(/\\(["\\nt])/) do
          case $1
          when '"' then '"'
          when "\\" then "\\"
          when "n" then "\n"
          when "t" then "\t"
          end
        end
      elsif str.length >= 2 && str.start_with?("'") && str.end_with?("'")
        str[1..-2].gsub("''", "'")
      else
        str
      end
    end

    def parse_scalar(str)
      return true if str == "true"
      return false if str == "false"
      return nil if str == "null" || str == "~"

      unquote(str)
    end
  end
end
