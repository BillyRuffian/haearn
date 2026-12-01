# User preferences and data export functionality
# Manages preferred units, rest timers, password changes, and workout data exports
class SettingsController < ApplicationController
  before_action :set_user
  before_action :set_push_subscription_health

  # GET /settings
  # Shows settings page with preferences and export options
  def show
  end

  def update
    if @user.update(user_params)
      redirect_to settings_path, notice: 'Settings updated successfully.'
    else
      render :show, status: :unprocessable_entity
    end
  end

  # PATCH /settings/update_password
  # Changes user password with current password verification
  def update_password
    # Verify current password before allowing change
    unless @user.authenticate(params[:current_password])
      @user.errors.add(:current_password, 'is incorrect')
      render :show, status: :unprocessable_entity
      return
    end

    if params[:password].blank?
      @user.errors.add(:password, "can't be blank")
      render :show, status: :unprocessable_entity
      return
    end

    if @user.update(password_params)
      redirect_to settings_path, notice: 'Password changed successfully.'
    else
      render :show, status: :unprocessable_entity
    end
  end

  # GET /settings/export_data
  # Exports all user data as JSON (gyms, exercises, workouts, sets)
  # Useful for data portability and backups
  def export_data
    data = AccountDataExport.new(@user).data

    send_data data.to_json,
              filename: "haearn-export-#{Date.current}.json",
              type: 'application/json',
              disposition: 'attachment'
  end

  # GET /settings/export_csv
  # Exports workout history as CSV for analysis in Excel/Google Sheets
  def export_csv
    csv_data = AccountDataExport.new(@user).generate_workouts_csv

    send_data csv_data,
              filename: "haearn-workouts-#{Date.current}.csv",
              type: 'text/csv',
              disposition: 'attachment'
  end

  # GET /settings/export_prs
  # Exports personal records as CSV
  def export_prs
    csv_data = AccountDataExport.new(@user).generate_prs_csv

    send_data csv_data,
              filename: "haearn-prs-#{Date.current}.csv",
              type: 'text/csv',
              disposition: 'attachment'
  end

  private

  def set_user
    @user = Current.user
  end

  def set_push_subscription_health
    @push_subscription_health = WebPushNotificationService.subscription_health_for(user: @user)
  end

  def user_params
    params.require(:user).permit(:name, :email_address, :preferred_unit, :default_rest_seconds, :default_gym_id, :weekly_summary_email, :strength_scoring_sex, :notify_ai_analysis_push)
  end

  def password_params
    params.permit(:password, :password_confirmation)
  end
end
