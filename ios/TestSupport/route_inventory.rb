# Keep routing order so a new dynamic path cannot silently shadow a static one.
module IOSRouteInventory
  def self.mobile
    Rails.application.routes.routes.filter_map do |route|
      path = route.path.spec.to_s
      next unless path.start_with?('/api/v1/')

      controller = route.defaults[:controller]
      target = if controller
        "#{controller}##{route.defaults.fetch(:action)}"
      elsif route.app.respond_to?(:app) && route.app.app.equal?(ActionCable.server)
        'ActionCable.server'
      else
        raise "Unclassified mobile route: #{route.verb} #{path}"
      end
      "#{route.verb} #{path} #{target}"
    end
  end
end

if $PROGRAM_NAME == __FILE__
  Rails.root.join('ios/api_routes.txt').write(IOSRouteInventory.mobile.join("\n") + "\n")
end
