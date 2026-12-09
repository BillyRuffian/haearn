class ProgramCyclesController < ApplicationController
  before_action :prevent_caching

  def index
    [ params[:program_id], params[:before_id] ].compact.each do |value|
      return head :bad_request unless value.is_a?(String) && value.match?(/\A[1-9]\d{0,18}\z/)
    end

    @program = Current.user.training_programs.find(params[:program_id]) if params[:program_id]
    @page = ProgramCycleHistory.page(Current.user, program_id: @program&.id, before_id: params[:before_id])
  end

  def show
    cycle = ProgramCycleHistory.for_user(Current.user).find(params[:id])
    week = params[:week]
    return head :bad_request unless week.nil? || (week.is_a?(String) && week.match?(/\A[1-9]\d?\z/))

    @history = ProgramCycleHistory.new(user: Current.user, cycle: cycle).detail(week: week&.to_i)
    head :bad_request unless @history
  end

  private

  def prevent_caching
    response.headers['Cache-Control'] = 'no-store'
  end
end
