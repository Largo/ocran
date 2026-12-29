# frozen_string_literal: true
require "pathname"

module Ocran
  load File.expand_path("refine_pathname.rb", __dir__) unless defined? RefinePathname
  using RefinePathname

  class RuntimeEnvironment
    class << self
      alias save new
    end

    # Matches the bundler/setup feature by which `bundle exec` sets a
    # process up, whatever prefix the bundler gem happens to be installed
    # under.
    BUNDLER_SETUP_FEATURE = %r{[\\/]bundler[\\/]setup\.rb\z}

    attr_reader :env, :load_path, :loaded_features, :pwd, :loaded_specs

    def initialize
      @env = ENV.to_hash.freeze
      load_path = $LOAD_PATH.dup
      loaded_features = $LOADED_FEATURES.dup
      @pwd = Dir.pwd.freeze
      # The specs of the gems RubyGems had activated at this point. Taken
      # with the loaded features for the same reason: OCRAN goes on to
      # activate gems of its own while it builds (fiddle for DLL detection,
      # tempfile for the builder, ...), and those are not the application's.
      # Under `bundle exec` the snapshot taken before the dependency run is
      # the entire bundle, activated before OCRAN's first line runs, which is
      # what tells the build environment's gems apart from the application's.
      loaded_specs = defined?(Gem) ? Gem.loaded_specs.values : []

      if defined?(::Ruby::Box) && ::Ruby::Box.enabled?
        collect_ruby_box_environment(load_path, loaded_features, loaded_specs)
      end

      @load_path = load_path.freeze
      @loaded_features = loaded_features.freeze
      @loaded_specs = loaded_specs.freeze
    end

    # The names of the gems in #loaded_specs.
    def activated_gems
      @loaded_specs.map { |spec| spec.name }
    end

    # Whether Bundler had already set this process up when the snapshot was
    # taken. `bundle exec` arranges that through RUBYOPT (and, with newer
    # RubyGems, through the BUNDLER_SETUP variable), so bundler/setup is in
    # $LOADED_FEATURES before the command it runs gets to say anything.
    def bundler_setup_loaded?
      @loaded_features.any? { |feature| feature.to_s.match?(BUNDLER_SETUP_FEATURE) }
    end

    # Expands the given path using the working directory stored in this
    # instance as the base. This method resolves relative paths to
    # absolute paths, ensuring they are fully qualified based on the
    # working directory stored within this instance.
    def expand_path(path)
      File.expand_path(path, @pwd)
    end

    def find_load_path(path)
      path = Pathname.new(path) unless path.is_a?(Pathname)

      if path.absolute?
        # For an absolute path feature, find the load path that contains the feature
        # and determine the longest matching path (most specific path).
        @load_path.select { |load_path| path.subpath?(expand_path(load_path)) }
                  .max_by { |load_path| expand_path(load_path).length }
      else
        # For a relative path feature, find the load path where the expanded feature exists
        # and select the longest load path (most specific path).
        @load_path.select { |load_path| path.expand_path(load_path).exist? }
                  .max_by { |load_path| load_path.length }
      end
    end

    private

    # Ruby 4's Ruby::Box isolates each optional user box's $LOAD_PATH,
    # $LOADED_FEATURES, and Gem.loaded_specs from the main box. Union them
    # into the snapshot so dependencies required inside a box are packed too.
    def collect_ruby_box_environment(load_path, loaded_features, loaded_specs)
      seen_paths = load_path.to_h { |p| [p, true] }
      seen_features = loaded_features.to_h { |f| [f, true] }
      seen_specs = loaded_specs.to_h { |s| [s.full_name, true] }

      ObjectSpace.each_object(::Ruby::Box) do |box|
        next if (box.respond_to?(:main?) && box.main?) ||
                (box.respond_to?(:root?) && box.root?) ||
                (box.respond_to?(:master?) && box.master?)

        begin
          box_load_path = box.respond_to?(:load_path) ? box.load_path : box.eval("$LOAD_PATH")
          box_load_path.each do |dir|
            next if seen_paths[dir]

            seen_paths[dir] = true
            load_path << dir
          end
        rescue StandardError
          # Ignore inaccessible or partially initialized boxes.
        end

        begin
          box.eval("$LOADED_FEATURES").each do |feature|
            next if seen_features[feature]

            seen_features[feature] = true
            loaded_features << feature
          end
        rescue StandardError
          # Ignore inaccessible or partially initialized boxes.
        end

        begin
          box.eval("defined?(Gem) ? Gem.loaded_specs.values : []").each do |spec|
            key = spec.full_name
            next if seen_specs[key]

            seen_specs[key] = true
            loaded_specs << spec
          end
        rescue StandardError
          # Ignore inaccessible or partially initialized boxes.
        end
      end
    end
  end
end
