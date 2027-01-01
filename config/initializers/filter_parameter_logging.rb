# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc,
  :'cf-turnstile-response', :verification_code, :challenge_id, :watch_code, :watch_challenge, :watch_verifier, :watch_grant_digest, :authorization, :cookie,
  :endpoint, :p256dh, /\Aauth\z/i,
  :name, :location, :notes, :description, :form_cues, :exercise_set, :pain_note,
  :body_metric, :apple_health_weights, :strength_scoring_sex, :weight_kg, /_cm\z/i, :sample_digest,
  :photo, :image_base64
]
