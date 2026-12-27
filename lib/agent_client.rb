require "ipaddr"
require "net/http"

# Reads one Hostvitals agent, as described in api/openapi.yaml.
#
# What an agent answers is not trusted: only the fields listed here are kept, and only with the right type.
class AgentClient
  # The problem is one of the names under "agent_problems" in config/locales/en.yml.
  # No error holds the token or anything the other side sent.
  class Error < StandardError
    attr_reader :problem

    def initialize(problem)
      @problem = problem.to_s
      super(I18n.t(@problem, scope: :agent_problems))
    end
  end

  SECONDS = 5 # for connecting and both answers together
  LONGEST_ANSWER = 1.megabyte

  INFO = { "hostname" => String, "os" => String, "kernel" => String, "architecture" => String,
           "uptimeSeconds" => Numeric, "agentVersion" => String }.freeze
  GROUPS = {
    "cpu" => { "usedRatio" => Numeric, "cores" => Numeric },
    "memory" => { "totalBytes" => Numeric, "availableBytes" => Numeric, "usedRatio" => Numeric,
                  "swapTotalBytes" => Numeric, "swapUsedBytes" => Numeric },
    "load" => { "avg1" => Numeric, "avg5" => Numeric, "avg15" => Numeric }
  }.freeze
  LISTS = {
    "disks" => { "mount" => String, "device" => String, "filesystem" => String, "totalBytes" => Numeric,
                 "usedBytes" => Numeric, "availableBytes" => Numeric, "usedRatio" => Numeric },
    "network" => { "interface" => String, "receiveBytesTotal" => Numeric, "transmitBytesTotal" => Numeric,
                   "receiveBytesPerSecond" => Numeric, "transmitBytesPerSecond" => Numeric },
    "io" => { "device" => String, "readBytesTotal" => Numeric, "writeBytesTotal" => Numeric,
              "readBytesPerSecond" => Numeric, "writeBytesPerSecond" => Numeric }
  }.freeze

  Reading = Data.define(:info, :snapshot)

  # Turns what a person typed into an address this client accepts, or returns nil.
  # Without HTTPS anyone on the way can read the token, so only this machine may do without it.
  def self.clean_url(text)
    uri = URI.parse(text.to_s.strip)
    return unless uri.is_a?(URI::HTTP) && uri.host.present? && uri.port.to_i.between?(1, 65_535)
    return if uri.userinfo || uri.query || uri.fragment
    return unless uri.is_a?(URI::HTTPS) || this_machine?(uri.hostname)

    uri.path = uri.path.sub(%r{/+\z}, "")
    uri.normalize.to_s.chomp("/")
  rescue URI::Error
    nil
  end

  def self.this_machine?(host)
    host.casecmp?("localhost") || IPAddr.new(host).loopback?
  rescue IPAddr::Error
    false
  end
  private_class_method :this_machine?

  # certificate: PEM text to trust in place of the public authorities.
  def initialize(url:, token:, certificate: nil)
    raise ArgumentError, "not an address of an agent" unless self.class.clean_url(url)

    @uri = URI.parse(url)
    @headers = { "Accept" => "application/json", "Accept-Encoding" => "identity", "Authorization" => "Bearer #{token}" }
    @certificate = certificate.presence
  end

  def inspect = "#<AgentClient>"

  # Reads the values and the description of the server.
  def read
    Timeout.timeout(SECONDS) do
      connection.start do |http|
        snapshot = keep_snapshot(get(http, "/v1/snapshot"))
        Reading.new(info: keep(get(http, "/v1/info"), INFO), snapshot:)
      end
    end
  rescue Timeout::Error
    raise Error, :timeout
  rescue Socket::ResolutionError
    raise Error, :unknown_name
  rescue OpenSSL::SSL::SSLError => error
    raise Error, certificate_problem(error.message)
  rescue Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError, Net::ProtocolError
    raise Error, :not_agent
  rescue SystemCallError, IOError
    raise Error, :unreachable
  end

  private

  def connection
    # The last argument ignores the http_proxy variable: the token goes to the agent and nobody else.
    http = Net::HTTP.new(@uri.hostname, @uri.port, nil)
    http.max_retries = 0
    http.open_timeout = http.read_timeout = http.write_timeout = SECONDS
    return http unless @uri.is_a?(URI::HTTPS)

    http.use_ssl = true
    http.verify_mode = OpenSSL::SSL::VERIFY_PEER
    if @certificate
      http.cert_store = OpenSSL::X509::Store.new
      OpenSSL::X509::Certificate.load(@certificate).each { |certificate| http.cert_store.add_cert(certificate) }
    end
    http
  end

  # Net::HTTP does not follow redirects, so a 3xx ends up as "not_agent".
  def get(http, path)
    body = +""
    response = http.request_get(@uri.path + path, @headers) do |answer|
      answer.read_body do |part|
        body << part
        raise Error, :not_agent if body.bytesize > LONGEST_ANSWER
      end
    end

    case response.code
    when "200" then parse(body)
    when "401" then raise Error, :token
    when "429" then raise Error, :busy
    when "500".."599" then raise Error, :agent_failed
    else raise Error, :not_agent
    end
  end

  def parse(body)
    JSON.parse(body.force_encoding(Encoding::UTF_8))
  rescue JSON::ParserError, EncodingError
    raise Error, :not_agent
  end

  def keep_snapshot(answer)
    raise Error, :not_agent unless answer.is_a?(Hash) && answer["collectedAt"].is_a?(String)

    snapshot = { "collectedAt" => Time.iso8601(answer["collectedAt"]).utc.iso8601 }
    GROUPS.each { |name, fields| snapshot[name] = keep(answer[name], fields) }
    LISTS.each do |name, fields|
      rows = answer[name]
      raise Error, :not_agent unless rows.nil? || rows.is_a?(Array)
      snapshot[name] = rows&.map { |row| keep(row, fields) }
    end
    snapshot
  rescue ArgumentError
    raise Error, :not_agent
  end

  # A value the agent could not read is null. It stays null, and never becomes 0.
  def keep(answer, fields)
    raise Error, :not_agent unless answer.is_a?(Hash)

    fields.to_h do |name, type|
      value = answer[name]
      raise Error, :not_agent unless value.nil? || (value.is_a?(type) && storable?(value))
      [ name, value ]
    end
  end

  # PostgreSQL cannot store a zero character, and JSON has no infinite numbers.
  def storable?(value)
    value.is_a?(String) ? value.valid_encoding? && value.exclude?("\0") : value.finite? && !value.negative?
  end

  def certificate_problem(message)
    case message
    when /hostname mismatch|IP address mismatch|does not match/i then :certificate_name
    when /expired|not yet valid/i then :certificate_dates
    when /certificate verify failed/i then :certificate_unknown
    else :no_https
    end
  end
end
