import { useState } from 'react';
import type { Session } from '@supabase/supabase-js';
import { AlertCircle, ArrowRight, CheckCircle2, Eye, EyeOff, LockKeyhole, Mail } from 'lucide-react';
import { isSupabaseConfigured, supabase } from '@/lib/supabase';
import { getErrorMessage } from '@/lib/format';

type AuthMode = 'signin' | 'signup' | 'reset';

export default function AuthPage({
  onAuthenticated,
}: {
  onAuthenticated: (session: Session) => void;
}) {
  const [mode, setMode] = useState<AuthMode>('signin');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [fullName, setFullName] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState('');
  const [message, setMessage] = useState('');

  const switchMode = (next: AuthMode) => {
    setMode(next);
    setError('');
    setMessage('');
  };

  const submit = async (event: React.FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    setError('');
    setMessage('');

    if (!isSupabaseConfigured) {
      setError('Supabase is not configured. Add the project URL and anonymous key to your environment.');
      return;
    }

    setSubmitting(true);
    try {
      if (mode === 'signin') {
        const { data, error: signInError } = await supabase.auth.signInWithPassword({
          email: email.trim(),
          password,
        });
        if (signInError) throw signInError;
        if (!data.session) throw new Error('Sign-in completed without a session.');
        onAuthenticated(data.session);
      } else if (mode === 'signup') {
        const { data, error: signUpError } = await supabase.auth.signUp({
          email: email.trim(),
          password,
          options: {
            data: { full_name: fullName.trim() },
          },
        });
        if (signUpError) throw signUpError;
        if (data.session) {
          onAuthenticated(data.session);
        } else {
          setMessage('Account created. Check your email to verify your address before signing in.');
          setMode('signin');
        }
      } else {
        const { error: resetError } = await supabase.auth.resetPasswordForEmail(email.trim(), {
          redirectTo: `${window.location.origin}/`,
        });
        if (resetError) throw resetError;
        setMessage('Password reset instructions have been sent to your email.');
      }
    } catch (caught) {
      setError(getErrorMessage(caught));
    } finally {
      setSubmitting(false);
    }
  };

  const title = mode === 'signin'
    ? 'Welcome back'
    : mode === 'signup'
      ? 'Create your account'
      : 'Reset your password';

  const description = mode === 'signin'
    ? 'Sign in to manage your clinic inventory.'
    : mode === 'signup'
      ? 'Start your secure clinic inventory workspace.'
      : 'Enter your email and we’ll send you a reset link.';

  return (
    <main className="auth-page">
      <section className="auth-brand-panel">
        <div className="auth-brand">
          <div className="brand-mark">M</div>
          <div><strong>MedStock</strong><span>Clinic inventory</span></div>
        </div>
        <div className="auth-brand-copy">
          <span className="auth-kicker">Reliable clinical operations</span>
          <h1>Stock control that keeps care moving.</h1>
          <p>Track batches, expiry dates, suppliers, and purchase orders from one calm workspace.</p>
        </div>
        <div className="auth-benefits">
          <span><CheckCircle2 size={18} /> Secure, clinic-scoped access</span>
          <span><CheckCircle2 size={18} /> Batch and expiry visibility</span>
          <span><CheckCircle2 size={18} /> Purchase and supplier control</span>
        </div>
      </section>

      <section className="auth-form-panel">
        <div className="auth-card">
          <div className="auth-mobile-brand">
            <div className="brand-mark">M</div>
            <strong>MedStock</strong>
          </div>
          <p className="eyebrow">{mode === 'reset' ? 'Account recovery' : 'Secure workspace'}</p>
          <h2>{title}</h2>
          <p className="auth-description">{description}</p>

          {error && <div className="auth-alert error"><AlertCircle size={18} /><span>{error}</span></div>}
          {message && <div className="auth-alert success"><CheckCircle2 size={18} /><span>{message}</span></div>}

          <form onSubmit={submit}>
            {mode === 'signup' && (
              <label className="auth-field">
                <span>Full name</span>
                <div><LockKeyhole size={18} /><input value={fullName} onChange={(event) => setFullName(event.target.value)} required minLength={2} autoComplete="name" placeholder="Your full name" /></div>
              </label>
            )}
            <label className="auth-field">
              <span>Email address</span>
              <div><Mail size={18} /><input type="email" value={email} onChange={(event) => setEmail(event.target.value)} required autoComplete="email" placeholder="you@clinic.com" /></div>
            </label>
            {mode !== 'reset' && (
              <label className="auth-field">
                <span>Password</span>
                <div>
                  <LockKeyhole size={18} />
                  <input type={showPassword ? 'text' : 'password'} value={password} onChange={(event) => setPassword(event.target.value)} required minLength={mode === 'signup' ? 8 : 6} autoComplete={mode === 'signup' ? 'new-password' : 'current-password'} placeholder={mode === 'signup' ? 'At least 8 characters' : 'Your password'} />
                  <button type="button" onClick={() => setShowPassword(!showPassword)} aria-label={showPassword ? 'Hide password' : 'Show password'}>{showPassword ? <EyeOff size={18} /> : <Eye size={18} />}</button>
                </div>
              </label>
            )}

            {mode === 'signin' && (
              <div className="auth-links">
                <span />
                <button type="button" onClick={() => switchMode('reset')}>Forgot password?</button>
              </div>
            )}

            <button className="auth-submit" type="submit" disabled={submitting}>
              {submitting ? 'Please wait…' : mode === 'signin' ? 'Sign in' : mode === 'signup' ? 'Create account' : 'Send reset link'}
              {!submitting && <ArrowRight size={18} />}
            </button>
          </form>

          <div className="auth-switch">
            {mode === 'signin' ? (
              <p>New to MedStock? <button type="button" onClick={() => switchMode('signup')}>Create an account</button></p>
            ) : (
              <p><button type="button" onClick={() => switchMode('signin')}>Back to sign in</button></p>
            )}
          </div>
        </div>
        <p className="auth-footer">Protected by Supabase authentication · Your clinic data remains private</p>
      </section>
    </main>
  );
}
