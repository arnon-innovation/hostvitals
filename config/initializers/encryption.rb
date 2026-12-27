# The tokens of the agents are encrypted before they are stored. The keys are made from
# SECRET_KEY_BASE, so that there is one secret to keep. If it changes, people have to type the tokens again.
Rails.application.configure do
  keys = Rails.application.key_generator
  config.active_record.encryption.primary_key = keys.generate_key("server tokens").unpack1("H*")
  config.active_record.encryption.key_derivation_salt = keys.generate_key("server tokens salt").unpack1("H*")
end
