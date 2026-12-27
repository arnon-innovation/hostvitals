require "socket"
require "yaml"

# A small server that answers as a test asks, right or wrong. Its good answers are the examples in api/openapi.yaml.
class FakeAgent
  API = YAML.load_file(Rails.root.join("../api/openapi.yaml"))
  TOKEN = "fake-agent-token-1234567890"

  def self.example(path) = API.dig("paths", path, "get", "responses", "200", "content", "application/json", "example")

  # A certificate made with "openssl req -x509", as the guide tells people to do.
  def self.certificate(name: "IP:127.0.0.1", from: Time.now - 60, to: Time.now + 3600)
    key = OpenSSL::PKey::EC.generate("prime256v1")
    certificate = OpenSSL::X509::Certificate.new
    certificate.version = 2
    certificate.serial = rand(1..1_000_000)
    certificate.subject = certificate.issuer = OpenSSL::X509::Name.parse("/CN=hostvitals")
    certificate.public_key = key
    certificate.not_before = from
    certificate.not_after = to
    extensions = OpenSSL::X509::ExtensionFactory.new(certificate, certificate)
    certificate.add_extension(extensions.create_extension("basicConstraints", "CA:TRUE", true))
    certificate.add_extension(extensions.create_extension("subjectAltName", name))
    [ certificate.sign(key, "SHA256"), key ]
  end

  attr_reader :url, :requests
  attr_accessor :answers

  # answers: path => body, [status, body, headers], or a block that gets the socket.
  def initialize(tls: nil, **answers)
    @answers = { "/v1/info" => self.class.example("/v1/info"), "/v1/snapshot" => self.class.example("/v1/snapshot") }.merge(answers)
    @requests = Queue.new
    @listener = TCPServer.new("127.0.0.1", 0)
    @url = "#{tls ? "https" : "http"}://127.0.0.1:#{@listener.local_address.ip_port}"
    @tls = tls && OpenSSL::SSL::SSLContext.new.tap { |context| context.cert, context.key = tls }
    @threads = []
    @main = Thread.new { loop { socket = @listener.accept; @threads << Thread.new { serve(socket) } } }
    @main.report_on_exception = false
  end

  def close
    @main.kill
    @threads.each(&:kill)
    @listener.close
  end

  private

  def serve(socket)
    if @tls
      socket = OpenSSL::SSL::SSLSocket.new(socket, @tls)
      socket.sync_close = true
      socket.accept
    else
      # What the real agent does when somebody speaks HTTPS to it and it has no certificate.
      first = socket.getbyte
      return socket.write("HTTP/1.0 400 Bad Request\r\n\r\n") if first == 0x16
      socket.ungetbyte(first) if first
    end

    while (line = socket.gets)
      path = line.split[1]
      headers = {}
      while (header = socket.gets&.chomp).present?
        name, value = header.split(": ", 2)
        headers[name.downcase] = value
      end
      @requests << [ path, headers ]
      answer(socket, headers, @answers[path])
    end
  rescue SystemCallError, IOError, OpenSSL::SSL::SSLError
    # The client went away, which some tests are about.
  ensure
    socket.close
  end

  def answer(socket, headers, answer)
    return answer.call(socket) if answer.respond_to?(:call)

    status, body, extra = answer.is_a?(Array) ? answer : [ 200, answer ]
    status, body = 401, { error: { code: "unauthorized", message: "no" } } if headers["authorization"] != "Bearer #{TOKEN}"
    body = body.to_json unless body.is_a?(String)
    lines = { "Content-Length" => body.bytesize, **extra.to_h }.map { |name, value| "#{name}: #{value}\r\n" }.join
    socket.write("HTTP/1.1 #{status} X\r\n#{lines}\r\n#{body}")
  end
end
