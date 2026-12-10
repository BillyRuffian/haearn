# Manages gym equipment/machines with support for photos, weight ratios, and display units
# Weight ratios handle pulley systems (e.g., 2:1 cables where you lift half the selected weight)
# Display units allow tracking what the machine shows vs what weight is actually lifted
class MachinesController < ApplicationController
  before_action :set_gym
  before_action :set_machine, only: %i[show edit update destroy photo delete_photo retire reactivate]

  # Redirects to gym show page (machines are displayed there)
  def index
    redirect_to gym_path(@gym)
  end

  def show
    redirect_to gym_path(@gym)
  end

  def new
    @machine = build_machine_with_defaults
    @return_to = params[:return_to]
  end

  # POST /gyms/:gym_id/machines
  # Creates new equipment/machine for the gym
  # Supports return_to for workout setup flow (create machine, then select it)
  def create
    @machine = @gym.machines.build(machine_params_with_defaults)

    respond_to do |format|
      if @machine.save
        # Support for workout flow: create machine, then return to machine picker
        if params[:return_to].present?
          # Append machine_id param to auto-select the newly created machine
          safe_url = safe_return_to_with_param(params[:return_to], :machine_id, @machine.id, fallback: gym_path(@gym))
          format.html { redirect_to safe_url, notice: 'Equipment added!' }
          format.turbo_stream { redirect_to safe_url, notice: 'Equipment added!' }
        else
          format.turbo_stream do
            render turbo_stream: [
              turbo_stream.prepend('machines', partial: 'machines/machine', locals: { machine: @machine, gym: @gym }),
              turbo_stream.update('new_machine_form', partial: 'machines/form', locals: { machine: build_machine_with_defaults, gym: @gym })
            ]
          end
          format.html { redirect_to gym_path(@gym), notice: 'Equipment added successfully.' }
        end
      else
        @return_to = params[:return_to]
        format.turbo_stream { render turbo_stream: turbo_stream.update('new_machine_form', partial: 'machines/form', locals: { machine: @machine, gym: @gym }) }
        format.html { render :new, status: :unprocessable_entity }
      end
    end
  end

  def edit
  end

  def update
    input = machine_params
    uploads = input.delete(:photos)&.compact_blank
    saved = @machine.with_lock do
      @machine.assign_attributes(input)
      @machine.photos = @machine.photos.blobs.to_a + uploads if uploads.present?
      @machine.save
    end
    respond_to do |format|
      if saved
        format.turbo_stream { render turbo_stream: turbo_stream.replace(@machine, partial: 'machines/machine', locals: { machine: @machine, gym: @gym }) }
        format.html { redirect_to gym_path(@gym), notice: 'Equipment updated successfully.' }
      else
        format.turbo_stream { render turbo_stream: turbo_stream.replace(@machine, partial: 'machines/edit_form', locals: { machine: @machine, gym: @gym }) }
        format.html { render :edit, status: :unprocessable_entity }
      end
    end
  end

  def photo
    response.headers['Cache-Control'] = 'no-store'
    attachment = @machine.photos_attachments.find(params[:photo_id])
    bytes = PrivatePhotoImage.for_display(attachment, thumbnail: params[:size] == 'thumbnail', max_pixels: Machine::MAX_PHOTO_PIXELS)
    send_data bytes, type: 'image/jpeg', disposition: 'inline'
  rescue PrivatePhotoImage::InvalidImage, ActiveStorage::FileNotFoundError
    head :not_found
  end

  def destroy
    case @machine.remove_from_library!
    when :deleted
      respond_to do |format|
        format.turbo_stream { render turbo_stream: turbo_stream.remove(@machine) }
        format.html { redirect_to gym_path(@gym), notice: 'Equipment deleted.' }
      end
    when :used_in_template
      redirect_to gym_path(@gym), status: :see_other, alert: 'A workout template still uses this equipment. Update the template before deleting it.'
    else
      redirect_to gym_path(@gym), status: :see_other, alert: 'This equipment is still in use. You can retire it to keep its history.'
    end
  end

  def retire
    @machine.update!(retired_at: Time.current)

    respond_to do |format|
      format.turbo_stream do
        prepare_gym_machines_panel
        render turbo_stream: turbo_stream.replace(
          'gym_machines_panel',
          partial: 'gyms/machines_panel',
          locals: {
            gym: @gym,
            machines: @machines,
            retired_machines: @retired_machines,
            new_machine: @new_machine
          }
        )
      end
      format.html { redirect_to gym_path(@gym), notice: "#{@machine.name} retired. It will stay in history but won't appear in future equipment pickers." }
    end
  end

  def reactivate
    @machine.update!(retired_at: nil)

    respond_to do |format|
      format.turbo_stream do
        prepare_gym_machines_panel
        render turbo_stream: turbo_stream.replace(
          'gym_machines_panel',
          partial: 'gyms/machines_panel',
          locals: {
            gym: @gym,
            machines: @machines,
            retired_machines: @retired_machines,
            new_machine: @new_machine
          }
        )
      end
      format.html { redirect_to gym_path(@gym), notice: "#{@machine.name} is active again." }
    end
  end

  # DELETE /gyms/:gym_id/machines/:id/delete_photo?photo_id=X
  # Removes a specific photo attachment from the machine
  def delete_photo
    @machine.with_lock { @machine.photos.find(params[:photo_id]).purge_later }

    respond_to do |format|
      format.turbo_stream { render turbo_stream: turbo_stream.remove("photo_#{params[:photo_id]}") }
      format.html { redirect_to edit_gym_machine_path(@gym, @machine), notice: 'Photo deleted.' }
    end
  end

  private

  def set_gym
    @gym = Current.user.gyms.find(params[:gym_id])
  end

  def set_machine
    @machine = @gym.machines.find(params[:id])
  end

  # Strong params including equipment type, weight calculations, and photos
  # weight_ratio: for pulley systems (0.5 = 2:1 ratio, you lift half)
  # display_unit: what unit the machine displays (kg/lbs)
  def machine_params
    params.require(:machine).permit(
      :name, :equipment_type, :weight_ratio, :display_unit, :notes,
      :seat_setting, :pin_setting, :handle_setting,
      photos: []
    )
  end

  def machine_params_with_defaults
    attrs = machine_params
    attrs[:display_unit] = Current.user.preferred_unit if attrs[:display_unit].blank?
    attrs
  end

  def build_machine_with_defaults
    @gym.machines.build(display_unit: Current.user.preferred_unit)
  end

  def prepare_gym_machines_panel
    @machines = @gym.machines.active.ordered
    @retired_machines = @gym.machines.retired.ordered
    @new_machine = build_machine_with_defaults
  end
end
