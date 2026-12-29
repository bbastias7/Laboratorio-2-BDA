import { useEffect, useState } from "react";

// Loads data for `key`. A new `revision` reloads it in the background, keeping the current data.
export default function useData(load, key, revision) {
  const [result, set] = useState({});
  useEffect(() => {
    const controller = new AbortController();
    const signal = controller.signal;
    Promise.resolve(load(signal))
      .then((data) => {
        if (!signal.aborted) set({ data, key });
      })
      .catch((error) => {
        if (!signal.aborted)
          set((previous) => ({
            data: previous.key === key ? previous.data : undefined,
            key,
            error:
              error instanceof TypeError
                ? "No se pudo conectar con el servidor."
                : error.message,
          }));
      });
    return () => controller.abort();
  }, [key, revision]);
  return result.key === key ? result : {};
}
