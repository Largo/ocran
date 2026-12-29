# frozen_string_literal: true
require_relative "file_path_set"

module Ocran
  # Zero-side-effect builder for `--dry-run`. Records every file, directory,
  # symlink, environment variable and entry command that Direction would pack,
  # without writing any output artifact, and formats a size breakdown report.
  class DryRunBuilder
    attr_reader :files, :dirs, :symlinks, :env, :exec_args, :data_size

    GEM_NAME_RE = %r{\A(?:lib/ruby/gems/[^/]+|gems)/(?:gems|specifications(?:/default)?|extensions/[^/]+/[^/]+)/([^/]+?)(?:\.gemspec)?(?:/|\z)}
    NATIVE_EXT_RE = /\.(?:so(?:\.\d+)*|dll|dylib|bundle)\z/i

    def initialize
      @file_set = FilePathSet.new
      @dir_set = FilePathSet.new
      @files = []
      @dirs = []
      @symlinks = []
      @env = {}
      @exec_args = nil
      @data_size = 0
      yield(self) if block_given?
    end

    def mkdir(target)
      return unless @dir_set.add?("/", target)

      @dirs << target.to_s
    end

    def cp(source, target)
      unless File.exist?(source)
        raise "The file does not exist (#{source})"
      end
      return unless @file_set.add?(source, target)

      size = File.size(source)
      @files << { source: source.to_s, target: target.to_s.tr("\\", "/"), size: size }
      @data_size += size
    end

    def symlink(link_path, target)
      @symlinks << [link_path.to_s, target.to_s]
    end

    def export(name, value)
      @env[name.to_s] = value.to_s
    end

    def exec(image, script, *argv)
      raise "Script is already set" if @exec_args

      @exec_args = [image.to_s, script.to_s, argv.map(&:to_s)]
    end

    # Groups recorded files by high-level category and per-gem size.
    def summary
      categories = Hash.new { |h, k| h[k] = { count: 0, bytes: 0 } }
      gems = Hash.new { |h, k| h[k] = { count: 0, bytes: 0 } }

      @files.each do |entry|
        target = entry[:target]
        size = entry[:size]
        cat = categorize(target)
        categories[cat][:count] += 1
        categories[cat][:bytes] += size

        if cat == :gems && (match = target.match(GEM_NAME_RE))
          gem_name = match[1]
          gems[gem_name][:count] += 1
          gems[gem_name][:bytes] += size
        end
      end

      {
        total_files: @files.size,
        total_dirs: @dirs.size,
        total_symlinks: @symlinks.size,
        total_bytes: @data_size,
        categories: categories,
        gems: gems.sort_by { |_, info| -info[:bytes] },
      }
    end

    def format_report(top_gems: 10)
      s = summary
      lines = []
      lines << "Dry-run summary (no output written):"
      lines << "  Total: #{s[:total_files]} files, #{s[:total_dirs]} dirs, #{s[:total_symlinks]} symlinks (#{format_bytes(s[:total_bytes])} uncompressed)"
      lines << ""
      lines << "  Breakdown by category:"
      %i[ruby_runtime native_libs stdlib gems app_files other].each do |cat|
        info = s[:categories][cat]
        next if info[:count].zero?

        pct = s[:total_bytes].zero? ? 0.0 : (info[:bytes] * 100.0 / s[:total_bytes])
        lines << format("    %-14s %5d files  %10s  (%5.1f%%)",
                        cat.to_s, info[:count], format_bytes(info[:bytes]), pct)
      end

      unless s[:gems].empty?
        lines << ""
        lines << "  Top gems by uncompressed size:"
        s[:gems].first(top_gems).each do |name, info|
          lines << format("    %-32s %4d files  %10s", name, info[:count], format_bytes(info[:bytes]))
        end
        if s[:gems].size > top_gems
          lines << "    ... and #{s[:gems].size - top_gems} more gem(s)"
        end
      end

      lines.join("\n")
    end

    private

    def categorize(target)
      if target.start_with?("src/")
        :app_files
      elsif target.match?(GEM_NAME_RE)
        :gems
      elsif target.start_with?("bin/") || target.start_with?("msys64/")
        target.match?(NATIVE_EXT_RE) ? :native_libs : :ruby_runtime
      elsif target.start_with?("lib/ruby/")
        target.match?(NATIVE_EXT_RE) ? :native_libs : :stdlib
      elsif target.match?(NATIVE_EXT_RE)
        :native_libs
      else
        :other
      end
    end

    def format_bytes(bytes)
      if bytes >= 1024 * 1024
        format("%.2f MiB", bytes / (1024.0 * 1024.0))
      elsif bytes >= 1024
        format("%.1f KiB", bytes / 1024.0)
      else
        "#{bytes} B"
      end
    end
  end
end
