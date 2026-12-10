require 'rails_helper'

RSpec.describe 'Offline active workout pages', type: :system, js: true do
  let(:workout) { workouts(:active_logging) }

  before do
    allow(TurnstileVerifier).to receive(:call).with(token: nil, remote_ip: anything, expected_action: 'login').and_return(:verified)
  end

  around do |example|
    rails_app = Capybara.app
    # Drop the connection for the worker as well as the page.
    Capybara.app = lambda do |env|
      if @offline
        env.fetch('rack.hijack').call.close
        [ -1, {}, [] ]
      else
        rails_app.call(env)
      end
    end
    example.run
  ensure
    Capybara.app = rails_app
  end

  it 'reopens the active session offline and removes the saved page on sign-out' do
    login(users(:system))
    wait_for_service_worker
    visit workout_path(workout)
    expect(page).to have_content(/system press/i)
    expect(workout_cache.map { |url| URI(url).path }).to eq([ workout_path(workout) ])

    without_server do
      visit root_path
      expect(page).to have_link('Resume cached workout', href: workout_path(workout))
      click_link 'Resume cached workout'
      expect(page).to have_content(/system press/i)
    end

    find('a.dropdown-toggle', text: /system browser user/i).click
    click_button 'Sign out'
    expect(page).to have_current_path(new_session_path)
    expect(workout_cache).to be_empty

    login(users(:two))
    without_server do
      visit workout_path(workout)
      expect(page).to have_content('Haearn is offline')
      expect(page).to have_no_content(/system press/i)
      expect(page).to have_no_link('Resume cached workout')
    end
  end

  def login(user)
    visit new_session_path
    fill_in 'Email', with: user.email_address
    fill_in 'Password', with: 'password'
    page.execute_script('document.querySelector(\'form[action="/session"]\').requestSubmit()')
    expect(page).to have_current_path(root_path)
    suppress_install_prompt
  end

  def wait_for_service_worker
    controlled = page.evaluate_async_script(<<~JS)
      const done = arguments[0];
      if (navigator.serviceWorker.controller) done(true);
      else navigator.serviceWorker.addEventListener('controllerchange', () => done(true), { once: true });
    JS
    expect(controlled).to eq(true)
  end

  def workout_cache
    page.evaluate_async_script(<<~JS)
      const done = arguments[0];
      caches.keys().then(async (keys) => {
        const name = keys.find(key => key.endsWith('-workout'));
        const entries = name ? await (await caches.open(name)).keys() : [];
        done(entries.map(request => request.url));
      });
    JS
  end

  def without_server
    @offline = true
    yield
  ensure
    @offline = false
  end
end
