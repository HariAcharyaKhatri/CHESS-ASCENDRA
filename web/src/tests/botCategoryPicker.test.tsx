import React, { useState } from 'react';
import { fireEvent, render, screen } from '@testing-library/react';
import { describe, expect, it } from 'vitest';
import roster from '../data/localBotRoster.json';
import { BotCategoryPicker } from '../components/BotCategoryPicker';

function Picker({ disabled = false }: { disabled?: boolean }) {
  const [selected, setSelected] = useState(roster[0].id);
  return <><output>{selected}</output><BotCategoryPicker bots={roster} selectedId={selected}
    onSelect={setSelected} stars={{ [roster[1].id]: 2 }} disabled={disabled}/></>;
}

describe('website bot category stack', () => {
  it('starts collapsed, opens one category and selects a bot without starting a game', () => {
    render(<Picker/>);
    const beginner = screen.getByRole('button', { name: /Beginner/ });
    expect(beginner.getAttribute('aria-expanded')).toBe('false');
    fireEvent.click(beginner);
    expect(beginner.getAttribute('aria-expanded')).toBe('true');
    const first = screen.getByRole('button', { name: /Krishna Kunal V/ });
    expect(first.getAttribute('aria-pressed')).toBe('true');
    expect(first.getAttribute('aria-label')).toMatch(/2 stars/);
    fireEvent.click(screen.getByRole('button', { name: /Kajal Khatri/ }));
    expect(screen.getByRole('button', { name: /Kajal Khatri/ }).getAttribute('aria-pressed')).toBe('true');
    fireEvent.click(screen.getByRole('button', { name: /Advanced/ }));
    expect(beginner.getAttribute('aria-expanded')).toBe('false');
    expect(screen.queryByRole('button', { name: /Kajal Khatri/ })).toBeNull();
  });
  it('does not change the opponent while a game is active', () => {
    render(<Picker disabled/>);
    fireEvent.click(screen.getByRole('button', { name: /Beginner/ }));
    expect((screen.getByRole('button', { name: /Krishna Kunal V/ }) as HTMLButtonElement).disabled).toBe(true);
    expect(screen.getByText(roster[0].id)).toBeTruthy();
  });
});
