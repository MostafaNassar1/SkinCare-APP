import { useState } from 'react'

const MAX_PICTURE = 10 * 1024 * 1024

export const problemWith = (file: File) => {
  if (!['image/jpeg', 'image/png'].includes(file.type)) return 'Choose a JPEG or PNG picture.'
  return file.size > MAX_PICTURE ? 'The picture is larger than 10 MB.' : ''
}

export interface ChosenPicture {
  file: File | null
  /** to show it before it is sent */
  url: string | null
  refused: string
  choose: (file: File) => void
  clear: () => void
}

/** The picture of something that does not exist yet: it waits here and is sent after "Add". */
export function useChosenPicture(): ChosenPicture {
  const [file, setFile] = useState<File | null>(null)
  const [preview, setPreview] = useState<{ file: File; url: string } | null>(null)
  const [refused, setRefused] = useState('')
  const choose = (next: File) => {
    const problem = problemWith(next)
    setRefused(problem)
    if (problem) return // the one chosen before stays
    setFile(next)
    // a data: address, because the site's security rules (vercel.json) refuse blob: pictures
    const reader = new FileReader()
    reader.onload = () => setPreview({ file: next, url: reader.result as string })
    reader.readAsDataURL(next)
  }
  return {
    file, url: preview && preview.file === file ? preview.url : null, refused, choose,
    clear: () => { setFile(null); setRefused('') },
  }
}
