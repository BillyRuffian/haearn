# Pin npm packages by running ./bin/importmap

pin 'application'
pin 'plate_loading', to: 'plate_loading.mjs'
pin 'workout_replay', to: 'workout_replay.mjs'
pin '@hotwired/turbo-rails', to: 'turbo.min.js'
pin '@hotwired/stimulus', to: 'stimulus.min.js'
pin '@hotwired/stimulus-loading', to: 'stimulus-loading.js'
pin_all_from 'app/javascript/controllers', under: 'controllers'
pin 'bootstrap', to: 'bootstrap.bundle.min.js'

# Chart.js - jsdelivr includes source maps
pin 'chart.js/auto', to: 'https://cdn.jsdelivr.net/npm/chart.js@4.4.0/auto/+esm', preload: true

# SortableJS for drag and drop
pin 'sortablejs', to: 'https://cdn.jsdelivr.net/npm/sortablejs@1.15.0/modular/sortable.esm.js'
