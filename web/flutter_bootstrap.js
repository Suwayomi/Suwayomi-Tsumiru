{{flutter_js}}
{{flutter_build_config}}

(async () => {
  let hosted = false;
  try {
    const response = await fetch(new URL('revision', document.baseURI), {cache: 'no-store'});
    hosted = response.status === 200 && /^v\d+\.\d+\.\d+/.test((await response.text()).trim());
  } catch (_) {}
  if (!hosted) {
    _flutter.loader.load({
      serviceWorkerSettings: {serviceWorkerVersion: {{flutter_service_worker_version}}}
    });
    return;
  }
  try {
    if ('serviceWorker' in navigator) {
      const scope = new URL('.', document.baseURI).href;
      const registrations = await navigator.serviceWorker.getRegistrations();
      const staleWorker = worker => {
        if (!worker) return false;
        const path = new URL(worker.scriptURL).pathname;
        return path.endsWith('/flutter_service_worker.js') || path.endsWith('/sw.js');
      };
      const staleRegistrations = registrations.filter(registration =>
        registration.scope === scope &&
        [registration.active, registration.waiting, registration.installing].some(staleWorker)
      );
      const controlledByStale = staleWorker(navigator.serviceWorker.controller);
      await Promise.all(staleRegistrations.map(registration => registration.unregister()));
      if (staleRegistrations.length && controlledByStale) {
        window.location.reload();
        return;
      }
    }
  } catch (error) {
    console.warn("Could not retire the Flutter service worker:", error);
  }
  _flutter.loader.load();
})();
