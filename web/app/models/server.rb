class Server < ApplicationRecord
  CONNECTION = %w[url token certificate].freeze
  LATE = 3.minutes

  belongs_to :account
  has_many :readings # the database deletes them and the alerts together with the server
  has_many :alerts

  encrypts :token

  normalizes :name, :token, with: ->(text) { text.strip }
  normalizes :url, with: ->(text) { AgentClient.clean_url(text) || text.strip }
  normalizes :certificate, with: ->(text) { text.strip.presence }

  validates :name, presence: true, length: { maximum: 100 }
  validates :url, length: { maximum: 500 }, uniqueness: { scope: :account_id, message: "is already in your list" }
  validate :url_leads_to_an_agent
  validates :token, presence: true, length: { maximum: 500 }
  validates :token, format: { with: /\A[\x21-\x7e]*\z/, message: "has a space or another character that a token cannot have" }
  validates :certificate, length: { maximum: 20_000 }
  validate :certificate_is_readable

  def latest_reading = readings.find_by(read_at: last_read_at)

  # Why there is no current reading, or nil. The queue may have stopped, and then nothing else would say so.
  def state = problem || ("not_read" if last_read_at < LATE.ago)

  # Saves only when the agent answers, so that a mistake shows at once. Keeps the answer as a reading.
  def connect_and_save
    return false unless valid?
    return save unless (changed & CONNECTION).any?

    reading = client.read
    transaction do
      save!
      store(reading)
    end
    true
  rescue AgentClient::Error => error
    errors.add(:base, error.message)
    false
  end

  # Reads the agent and stores the answer, or why there was none.
  def read
    connection = nil
    connection = connection_settings
    reading = client.read
    with_lock { store(reading) if connection_settings == connection }
  rescue AgentClient::Error => error
    with_lock do
      # Somebody may have changed the address while we were waiting for the old one.
      if connection.nil? || connection_settings == connection
        update_columns(problem: error.problem, failed_reads: failed_reads + 1)
        Alert.after_failure(self)
      end
    end
  end

  # This server, but with no token when the saved one can no longer be read. Rails cannot change a value it cannot read.
  def without_unreadable_token
    token
    self
  rescue ActiveRecord::Encryption::Errors::Decryption
    self.class.instantiate(attributes_before_type_cast.merge("token" => nil))
  end

  # Changes the settings a person typed. An empty token keeps the saved one.
  def assign_settings(settings)
    token = settings[:token].presence
    self.token = token if token
    assign_attributes(settings.except(:token))

    # Otherwise somebody using this account for a moment could have the saved token sent to their own address.
    self.token = nil if persisted? && url_changed? && !token
  end

  private

  def client = AgentClient.new(**connection_settings.symbolize_keys)

  def connection_settings
    { "url" => url, "token" => token, "certificate" => certificate }
  rescue ActiveRecord::Encryption::Errors::Decryption
    raise AgentClient::Error, :token_unreadable
  end

  def store(reading)
    now = Time.current
    readings.create!(read_at: now, snapshot: reading.snapshot)
    update_columns(info: reading.info, last_read_at: now, problem: nil, failed_reads: 0)
    Alert.after_reading(self, reading.snapshot["disks"])
  end

  def url_leads_to_an_agent
    return if AgentClient.clean_url(url)
    errors.add(:url, "must start with https:// and hold only a name or an IP address, and a port. " \
                     "Only an agent on the same machine as this app may use http://")
  end

  def certificate_is_readable
    return if certificate.nil?
    return errors.add(:certificate, "holds a private key. Paste tls.crt, and keep tls.key on the server") if certificate.include?("PRIVATE KEY")

    OpenSSL::X509::Certificate.load(certificate)
  rescue OpenSSL::X509::CertificateError
    errors.add(:certificate, "is not a certificate. It starts with -----BEGIN CERTIFICATE-----")
  end
end
