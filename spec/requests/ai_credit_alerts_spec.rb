require 'rails_helper'

RSpec.describe 'AI credit alerts', type: :request do
  let(:monitor) { AiCreditMonitor.current }
  let(:messages) { ActionMailer::Base.deliveries }

  before { messages.clear }

  def charge
    response = { usage: { input_tokens: 100_000, input_tokens_details: { cached_tokens: 50_000 },
      output_tokens: 2_000 }, service_tier: 'fast' }
    AiCreditMonitor.record(model: Ai::Config::ASTRA_MODEL, response: response)
  end

  it 'restricts calibration to administrators' do
    patch admin_ai_credits_path, params: { balance: '10', threshold: '5' }
    expect(response).to redirect_to(new_session_path)
    sign_in_as(users(:one))
    patch admin_ai_credits_path, params: { balance: '10', threshold: '5' }
    expect(response).to redirect_to(root_path)
    expect(monitor.calibrated_at).to be_nil
  end

  it 'shows the estimate and sends one private alert per active administrator at the threshold until reset' do
    sign_in_as(users(:admin))
    patch admin_ai_credits_path, params: { balance: '6', threshold: '5.00' }
    expect(response).to redirect_to(admin_root_path(anchor: 'ai-costs'))
    expect(AdminAuditLog.where(action: 'update_ai_credits').sole.admin_user).to eq(users(:admin))
    get admin_root_path
    expect(response.body).to include('Estimated remaining', '$6.00')
    users(:one).update!(admin: true)
    users(:two).update!(admin: true, deactivated_at: Time.current)
    AiCreditAlertJob.perform_now
    expect(messages).to be_empty
    charge
    expect(monitor.reload.remaining_usd).to eq(5)
    2.times { AiCreditAlertJob.perform_now }
    expect(messages.map(&:to)).to match_array([ [ users(:admin).email_address ], [ users(:one).email_address ] ])
    expect(messages.first.body.decoded).to include('$5.00', 'OpenAI Billing')
    monitor.calibrate!('6', '5')
    charge
    AiCreditAlertJob.perform_now
    expect(messages.size).to eq(4)
  end

  it 'rejects invalid credit input without resetting the warning' do
    sign_in_as(users(:admin))
    monitor.calibrate!('2', '5')
    patch admin_ai_credits_path, params: { balance: '1e8', threshold: '0' }
    expect(response).to have_http_status(:bad_request)
    expect(monitor.reload.remaining_usd).to eq(2)
  end

  it 'rechecks permissions and ignores superseded alerts at delivery' do
    admin = users(:admin)
    monitor.calibrate!('1', '5')
    claim = monitor.claim_for(admin.id)
    admin.update!(admin: false)
    AiCreditMailer.warning(admin.id, *claim).deliver_now
    admin.update!(admin: true)
    monitor.calibrate!('2', '5')
    AiCreditMailer.warning(admin.id, *claim).deliver_now
    expect(messages).to be_empty
  end

  it 'distinguishes missing pricing from a confirmed outage' do
    monitor.calibrate!('10', '5')
    AiCreditMonitor.record(model: 'unknown', response: { usage: { input_tokens: 100, output_tokens: 3 } })
    AiCreditAlertJob.perform_now
    expect(messages.last.body.decoded).to include('could not price')
    2.times do
      AiCreditMonitor.record(billing_error: 'credit_balance_exhausted')
      AiCreditAlertJob.perform_now
    end
    expect(messages.size).to eq(2)
    expect(messages.last.body.decoded).to include('credits are exhausted')
  end

  it 'alerts on quota errors even without calibration and rearms after recovery' do
    AiCreditMonitor.record(billing_error: 'insufficient_quota')
    AiCreditAlertJob.perform_now
    expect(messages.last.body.decoded).to include('quota limit')
    charge
    expect(monitor.reload.alert).to be_nil
    AiCreditMonitor.record(billing_error: 'insufficient_quota')
    AiCreditAlertJob.perform_now
    expect(messages.size).to eq(2)
  end
end
