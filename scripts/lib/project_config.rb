# frozen_string_literal: true

require "digest"
require "ipaddr"
require "json"
require "securerandom"
require "uri"
require "yaml"

module RailsPressProjectConfig
  MAX_MANIFEST_BYTES = 1_048_576
  MAX_BINDING_BYTES = 16_384
  OversizedFile = Class.new(StandardError)
  Result = Struct.new(:payload, :exit_status, :context, keyword_init: true)
  Context = Struct.new(
    :manifest_path, :values, :canonical_host, :canonical_api_base,
    :token_path, :canonical_token_path, :home, :binding_path,
    keyword_init: true
  )

  module_function

  def parse_start(arguments, usage:, allow_replace: false)
    arguments = arguments.dup
    replace = arguments.delete("--replace") if allow_replace
    return [Dir.pwd, replace] if arguments.empty?
    return [arguments.fetch(1), replace] if arguments.length == 2 && arguments.first == "--start"

    result({ status: "error", errors: [usage] }, 64)
  end

  def validate(start_argument, environment: ENV)
    start = File.expand_path(start_argument)
    return result({ status: "error", errors: ["start path is not a directory: #{start}"] }, 64) unless File.directory?(start)

    home_value = environment["HOME"]
    unless home_value&.start_with?(File::SEPARATOR)
      return result({ status: "invalid", errors: ["HOME must be an absolute path"] }, 2)
    end

    display_home = File.expand_path(home_value)
    unless File.directory?(display_home)
      return result({ status: "invalid", errors: ["HOME must name an existing directory: #{display_home}"] }, 2)
    end
    canonical_home = File.realpath(display_home)

    search_directories = ancestors(start)
    manifest = search_directories.map { |directory| File.join(directory, "RAILSPRESS.md") }.find do |path|
      File.file?(path) || File.symlink?(path)
    end
    return result({ status: "not_found", start: start }, 3) unless manifest
    if File.symlink?(manifest)
      return result({ status: "invalid", manifest_path: manifest, errors: ["RAILSPRESS.md must not be a symlink"] }, 2)
    end

    raw = read_limited(manifest, MAX_MANIFEST_BYTES, "RAILSPRESS.md")
    errors = []
    frontmatter = raw.match(/\A---[ \t]*\r?\n(.*?)\r?\n---[ \t]*\r?\n/m)&.captures&.first
    errors << "RAILSPRESS.md must begin with YAML frontmatter delimited by ---" unless frontmatter

    configuration = parse_frontmatter(frontmatter, errors)
    values = required_values(configuration, errors)
    host_uri = http_uri(values["host"], "host", errors) if values["host"]
    api_uri = http_uri(values["api_base"], "api_base", errors) if values["api_base"]

    if host_uri && api_uri && origin(host_uri) != origin(api_uri)
      errors << "railspress.api_base must use the same origin as railspress.host"
    end
    errors << "railspress.api_base path must end with /api/v1" if api_uri && !api_uri.path.end_with?("/api/v1")

    token_path = expand_token_path(values["token_file"], display_home, errors)
    token_root = File.join(display_home, ".railspress", "tokens")
    canonical_token_root = resolved_path(token_root)
    canonical_token_path = resolved_path(token_path) if token_path

    if token_path && !token_path.start_with?(token_root + File::SEPARATOR)
      errors << "railspress.token_file must name a file under $HOME/.railspress/tokens/"
    end
    if canonical_token_path && !canonical_token_path.start_with?(canonical_token_root + File::SEPARATOR)
      errors << "railspress.token_file must resolve under $HOME/.railspress/tokens/"
    end
    errors.concat(symlink_errors(display_home, token_path)) if token_path

    repository_boundary = search_directories.last
    project_root = File.exist?(File.join(repository_boundary, ".git")) ? repository_boundary : File.dirname(manifest)
    canonical_project_root = resolved_path(project_root)
    if canonical_token_path && within?(canonical_token_path, canonical_project_root)
      errors << "railspress.token_file must not point inside the project checkout"
    end

    if raw.match?(/\bAuthorization\s*:/i) || raw.match?(/\btoken\s*:/i) || raw.match?(/\brp(?:b)?_[a-z0-9_]+/i)
      errors << "RAILSPRESS.md must not contain credentials or Authorization headers"
    end

    return result({ status: "invalid", manifest_path: manifest, errors: errors.uniq }, 2) unless errors.empty?

    canonical_host = canonical_url(host_uri)
    canonical_api_base = canonical_url(api_uri)
    binding_root = File.join(canonical_home, ".railspress", "bindings")
    binding_path = File.join(binding_root, "#{Digest::SHA256.hexdigest(canonical_token_path)}.json")
    context = Context.new(
      manifest_path: manifest, values: values, canonical_host: canonical_host,
      canonical_api_base: canonical_api_base, token_path: token_path,
      canonical_token_path: canonical_token_path, home: canonical_home,
      binding_path: binding_path
    )
    result(base_payload(context, "validated"), 0, context)
  rescue OversizedFile => error
    result({ status: "invalid", errors: [error.message] }, 2)
  rescue SystemCallError => error
    result({ status: "invalid", errors: ["cannot inspect project configuration safely: #{error.message}"] }, 2)
  end

  def check_trust(validation)
    return validation unless validation.exit_status.zero?

    context = validation.context
    storage_error = trust_storage_error(context)
    return result(base_payload(context, "invalid").merge(errors: [storage_error]), 2, context) if storage_error

    unless File.exist?(context.binding_path)
      return result(base_payload(context, "untrusted").merge(reason: "missing_binding"), 5, context)
    end

    binding = JSON.parse(read_limited(context.binding_path, MAX_BINDING_BYTES, "trust binding"))
    if binding == binding_record(context)
      result(base_payload(context, "ok"), 0, context)
    else
      result(base_payload(context, "trust_mismatch").merge(reason: "binding_mismatch"), 6, context)
    end
  rescue OversizedFile => error
    result(base_payload(context, "invalid").merge(errors: [error.message]), 2, context)
  rescue JSON::ParserError => error
    result(base_payload(context, "invalid").merge(errors: ["trust binding is invalid JSON: #{error.message}"]), 2, context)
  rescue SystemCallError => error
    result(base_payload(context, "invalid").merge(errors: ["cannot read trust binding safely: #{error.message}"]), 2, context)
  end

  def trust(validation, replace: false)
    return validation unless validation.exit_status.zero?

    context = validation.context
    existing = check_trust(validation)
    return result(base_payload(context, "trusted").merge(action: "unchanged"), 0, context) if existing.exit_status.zero?
    return existing unless [5, 6].include?(existing.exit_status)
    return existing if existing.exit_status == 6 && !replace

    write_binding(context)
    action = existing.exit_status == 6 ? "replaced" : "created"
    result(base_payload(context, "trusted").merge(action: action), 0, context)
  rescue SystemCallError => error
    result(base_payload(context, "error").merge(errors: ["cannot write trust binding: #{error.message}"]), 4, context)
  end

  def write_binding(context)
    binding_directory = File.dirname(context.binding_path)
    ensure_private_directory(File.join(context.home, ".railspress"))
    ensure_private_directory(binding_directory)

    temporary = File.join(binding_directory, ".binding-#{Process.pid}-#{SecureRandom.hex(8)}")
    begin
      File.open(temporary, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
        file.write(JSON.generate(binding_record(context)))
        file.write("\n")
        file.flush
        file.fsync
      end
      File.chmod(0o600, temporary)
      File.rename(temporary, context.binding_path)
    ensure
      File.unlink(temporary) if File.exist?(temporary) || File.symlink?(temporary)
    end
  end

  def ensure_private_directory(path)
    if File.symlink?(path)
      raise Errno::EPERM, "refusing symlink trust directory #{path}"
    elsif File.exist?(path)
      stat = File.lstat(path)
      raise Errno::ENOTDIR, path unless stat.directory?
      raise Errno::EPERM, "trust directory is not owned by current user: #{path}" unless stat.uid == Process.uid
    else
      Dir.mkdir(path, 0o700)
    end
    File.chmod(0o700, path)
  end

  def trust_storage_error(context)
    railspress_directory = File.join(context.home, ".railspress")
    directory = File.dirname(context.binding_path)
    binding_path = context.binding_path
    if File.symlink?(railspress_directory)
      return "trust storage directory must not be a symlink: #{railspress_directory}"
    end
    if File.exist?(railspress_directory)
      stat = File.lstat(railspress_directory)
      return "trust storage directory is not private: #{railspress_directory}" unless stat.directory? && stat.uid == Process.uid && (stat.mode & 0o077).zero?
    end
    if File.symlink?(directory)
      return "trust binding directory must not be a symlink: #{directory}"
    end
    if File.exist?(directory)
      stat = File.lstat(directory)
      return "trust binding directory is not private: #{directory}" unless stat.directory? && stat.uid == Process.uid && (stat.mode & 0o077).zero?
    end

    return nil unless File.exist?(binding_path) || File.symlink?(binding_path)
    stat = File.lstat(binding_path)
    return "trust binding must be a regular non-symlink file: #{binding_path}" unless stat.file? && !stat.symlink?
    return "trust binding is not owned by current user: #{binding_path}" unless stat.uid == Process.uid
    return "trust binding is not owner-only: #{binding_path}" unless (stat.mode & 0o077).zero?
    return "trust binding has multiple hard links: #{binding_path}" unless stat.nlink == 1

    nil
  end

  def binding_record(context)
    { "host" => context.canonical_host, "api_base" => context.canonical_api_base, "token_path" => context.canonical_token_path }
  end

  def base_payload(context, status)
    {
      status: status, manifest_path: context.manifest_path,
      railspress: context.values.merge("token_path" => context.token_path),
      binding_path: context.binding_path
    }
  end

  def parse_frontmatter(frontmatter, errors)
    return nil unless frontmatter
    document = YAML.safe_load(frontmatter, permitted_classes: [], permitted_symbols: [], aliases: false)
    configuration = document.is_a?(Hash) ? document["railspress"] : nil
    errors << "frontmatter must contain a railspress mapping" unless configuration.is_a?(Hash)
    configuration
  rescue Psych::Exception => error
    errors << "frontmatter is invalid YAML: #{error.message.lines.first.to_s.strip}"
    nil
  end

  def read_limited(path, maximum, label)
    content = File.open(path, "rb") { |file| file.read(maximum + 1) || "".b }
    raise OversizedFile, "#{label} exceeds the #{maximum}-byte safety limit" if content.bytesize > maximum
    content
  end

  def required_values(configuration, errors)
    values = {}
    if configuration.is_a?(Hash)
      %w[host api_base token_file].each do |field|
        value = configuration[field]
        if !value.is_a?(String) || value.strip.empty?
          errors << "railspress.#{field} must be a non-empty string"
        else
          values[field] = value
        end
      end
    end
    values
  end

  def http_uri(value, field, errors)
    uri = URI.parse(value)
    unless %w[http https].include?(uri.scheme) && uri.host && !uri.userinfo && !uri.query && !uri.fragment
      errors << "railspress.#{field} must be an absolute HTTP(S) URL without credentials, query, or fragment"
      return nil
    end
    errors << "railspress.#{field} must use HTTPS except for literal loopback hosts" if uri.scheme == "http" && !loopback_host?(uri.host)
    uri
  rescue URI::InvalidURIError
    errors << "railspress.#{field} must be a valid absolute URL"
    nil
  end

  def loopback_host?(host)
    candidate = host.downcase
    return true if candidate == "localhost"
    candidate = candidate[1..-2] if candidate.start_with?("[") && candidate.end_with?("]")
    IPAddr.new(candidate).loopback?
  rescue IPAddr::InvalidAddressError
    false
  end

  def canonical_url(uri)
    normalized = uri.normalize
    normalized.scheme = normalized.scheme.downcase
    normalized.host = normalized.host.downcase
    normalized.to_s
  end

  def origin(uri)
    [uri.scheme.downcase, uri.host.downcase, uri.port]
  end

  def expand_token_path(value, home, errors)
    return nil unless value
    path = if value.start_with?("$HOME/")
      File.expand_path(value.delete_prefix("$HOME/"), home)
    elsif value.start_with?(File::SEPARATOR)
      File.expand_path(value)
    end
    errors << "railspress.token_file must be absolute or begin with $HOME/" unless path
    path
  end

  def symlink_errors(home, token_path)
    errors = []
    relative = token_path.delete_prefix(home + File::SEPARATOR)
    return errors if relative == token_path
    current = home
    relative.split(File::SEPARATOR).each do |component|
      current = File.join(current, component)
      break unless File.exist?(current) || File.symlink?(current)
      errors << "railspress.token_file path must not contain symlinks: #{current}" if File.symlink?(current)
    end
    errors
  end

  def ancestors(path)
    result = []
    current = path
    loop do
      result << current
      break if File.exist?(File.join(current, ".git"))
      parent = File.dirname(current)
      break if parent == current
      current = parent
    end
    result
  end

  def resolved_path(path)
    unresolved = []
    current = File.expand_path(path)
    until File.exist?(current) || File.symlink?(current)
      parent = File.dirname(current)
      break if parent == current
      unresolved.unshift(File.basename(current))
      current = parent
    end
    File.join(File.realpath(current), *unresolved)
  end

  def within?(path, root)
    path == root || path.start_with?(root + File::SEPARATOR)
  end

  def result(payload, exit_status, context = nil)
    Result.new(payload: payload, exit_status: exit_status, context: context)
  end
end
