import { useEffect, useState } from 'react';
import type { Session } from '@supabase/supabase-js';
import AuthPage from '@/AuthPage';
import App from '@/App';
import { supabase } from '@/lib/supabase';

export default function AuthGate() {
  const [session, setSession] = useState<Session | null>(null);
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    let mounted = true;
    supabase.auth.getSession().then(({ data }) => {
      if (mounted) {
        setSession(data.session);
        setLoading(false);
      }
    });

    const { data } = supabase.auth.onAuthStateChange((_event, nextSession) => {
      if (mounted) setSession(nextSession);
    });

    return () => {
      mounted = false;
      data.subscription.unsubscribe();
    };
  }, []);

  if (loading) {
    return <div className="auth-loading"><div className="brand-mark">M</div><span>Loading your workspace…</span></div>;
  }

  if (!session) {
    return <AuthPage onAuthenticated={setSession} />;
  }

  return <App session={session} />;
}
