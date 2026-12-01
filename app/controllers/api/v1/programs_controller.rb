module Api
  module V1
    class ProgramsController < BaseController
      before_action :find_program, only: %i[show update destroy activate complete create_session update_session delete_session]

      def index
        render json: mobile_user.training_programs.available.ordered.map { |program| summary(program) }
      end

      def show
        render json: detail
      end

      def create
        @program = mobile_user.training_programs.create!(program_input)
        render json: detail, status: :created
      end

      def update
        @program.update!(program_input)
        render json: detail
      end

      def destroy
        @program.archive!
        head :no_content
      end

      def activate
        attributes = params.expect(cycle: [ :starts_on ])
        @program.activate!(starts_on: attributes[:starts_on])
        render json: detail
      end

      def complete
        @program.program_cycles.active.find(params[:cycle_id]).complete!
        render json: detail
      end

      def create_session
        @program.program_sessions.create!(session_input)
        render json: detail, status: :created
      end

      def update_session
        @program.program_sessions.find(params[:session_id]).update!(session_input)
        render json: detail
      end

      def delete_session
        session = @program.program_sessions.find(params[:session_id])
        unless session.destroy
          return render json: { error: 'validation_failed', details: session.errors.full_messages }, status: :unprocessable_entity
        end

        render json: detail
      end

      private

      def find_program
        @program = mobile_user.training_programs.available.find(params[:id])
      end

      def program_input
        params.expect(program: %i[name description weeks_count])
      end

      def session_input
        attributes = params.expect(session: %i[workout_template_id name notes week_number weekday volume_percent intensity_percent])
        if attributes[:workout_template_id].present?
          attributes[:workout_template_id] = mobile_user.workout_templates.find(attributes[:workout_template_id]).id
        end
        attributes
      end

      def summary(program)
        { id: program.id, name: program.name, description: program.description, weeks_count: program.weeks_count }
      end

      def detail
        summary(@program).merge(
          sessions: @program.program_sessions.includes(:workout_template).ordered.map { |session| PlanningPayload.session(session) },
          cycles: @program.program_cycles.recent.limit(5).map { |cycle| PlanningPayload.cycle(cycle) }
        )
      end
    end
  end
end
