# Be sure to restart your server when you modify this file.

# Version of your assets, change this if you want to expire all your assets.
Rails.application.config.assets.version = '1.0'

# Propshaft uses Rails MIME registrations when serving assets.
Mime::Type.register_alias 'text/javascript', :mjs

# Add additional assets to the asset load path.
# Rails.application.config.assets.paths << Emoji.images_path
Rails.application.config.assets.paths << Rails.root.join('node_modules/bootstrap-icons/font')
Rails.application.config.assets.paths << Rails.root.join('node_modules/bootstrap/dist/js')
Rails.application.config.assets.precompile << 'bootstrap.bundle.min.js'
