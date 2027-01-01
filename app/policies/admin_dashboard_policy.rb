class AdminDashboardPolicy < ApplicationPolicy
  def index?
    user.admin?
  end

  def update_ai_credits?
    user.admin?
  end

  def update_registration?
    user.admin?
  end
end
