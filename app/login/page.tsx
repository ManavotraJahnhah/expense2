'use client';

import { useState } from 'react';
import { useRouter } from 'next/navigation';
import { supabase } from '@/lib/supabase';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card';
import { Layers } from 'lucide-react';

export default function LoginPage() {
  const router = useRouter();
  const [mode, setMode] = useState<'sign-in' | 'sign-up'>('sign-in');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [message, setMessage] = useState<string | null>(null);

  async function submit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    setError(null);
    setMessage(null);

    try {
      if (mode === 'sign-in') {
        const { error: authError } = await supabase.auth.signInWithPassword({ email, password });
        if (authError) throw authError;
        const returnTo = window.sessionStorage.getItem('auth:return-to') ?? '/';
        window.sessionStorage.removeItem('auth:return-to');
        router.replace(returnTo);
      } else {
        const { data, error: authError } = await supabase.auth.signUp({ email, password });
        if (authError) throw authError;
        if (data.session) {
          const returnTo = window.sessionStorage.getItem('auth:return-to') ?? '/';
          window.sessionStorage.removeItem('auth:return-to');
          router.replace(returnTo);
        } else {
          setMessage('Check your email to confirm your account, then sign in.');
        }
      }
    } catch (authError) {
      setError(authError instanceof Error ? authError.message : 'Authentication failed');
    } finally {
      setBusy(false);
    }
  }

  return (
    <main className="min-h-screen flex items-center justify-center bg-background p-4">
      <Card className="w-full max-w-md">
        <CardHeader>
          <div className="flex items-center gap-3 mb-2">
            <div className="w-9 h-9 rounded-xl bg-primary flex items-center justify-center">
              <Layers className="w-5 h-5 text-primary-foreground" />
            </div>
            <span className="text-lg font-bold">CoShare</span>
          </div>
          <CardTitle>{mode === 'sign-in' ? 'Sign in' : 'Create your account'}</CardTitle>
          <CardDescription>
            Sign in to view households you belong to or request access with a household link.
          </CardDescription>
        </CardHeader>
        <CardContent>
          <form onSubmit={submit} className="space-y-4">
            <div className="space-y-2">
              <Label htmlFor="email">Email</Label>
              <Input
                id="email"
                type="email"
                autoComplete="email"
                required
                value={email}
                onChange={(event) => setEmail(event.target.value)}
              />
            </div>
            <div className="space-y-2">
              <Label htmlFor="password">Password</Label>
              <Input
                id="password"
                type="password"
                autoComplete={mode === 'sign-in' ? 'current-password' : 'new-password'}
                minLength={6}
                required
                value={password}
                onChange={(event) => setPassword(event.target.value)}
              />
            </div>
            {error && <p className="text-sm text-destructive">{error}</p>}
            {message && <p className="text-sm text-foreground">{message}</p>}
            <Button className="w-full" disabled={busy}>
              {busy ? 'Please wait...' : mode === 'sign-in' ? 'Sign in' : 'Create account'}
            </Button>
          </form>
          <p className="text-sm text-center text-muted-foreground mt-5">
            {mode === 'sign-in' ? 'New to CoShare?' : 'Already have an account?'}{' '}
            <button
              type="button"
              className="text-primary underline underline-offset-4"
              onClick={() => {
                setMode(mode === 'sign-in' ? 'sign-up' : 'sign-in');
                setError(null);
                setMessage(null);
              }}
            >
              {mode === 'sign-in' ? 'Create account' : 'Sign in'}
            </button>
          </p>
        </CardContent>
      </Card>
    </main>
  );
}
